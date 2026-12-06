// Copyright (c) 2026 Pingolin LLC
//
// This file is part of Pingolin Note.
//
// Pingolin Note is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.
//
// Pingolin Note is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the
// GNU General Public License for more details.
//
// You should have received a copy of the GNU General Public License
// along with Pingolin Note. If not, see <https://www.gnu.org/licenses/>.

import Foundation
import WebKit
import PingolinNoteSDK

/// The web shell's only way to use this account's private keys.
///
/// The page is fetched live from the note origin on every launch, so whatever
/// the server (or anything in front of it) returns that day runs with
/// whatever the shell hands it. So it is never handed the X25519 sharing private
/// key (which also opens every Track circle-key wrap addressed to this account)
/// or the Ed25519 signing secret: it gets the vault key and the two public keys
/// (`WebAppKeyHandoff`), and asks this bridge for the operations that need a
/// private key. The keys never leave the Keychain for the page; a malicious page
/// can use the bridge while it is being served, but cannot take the identity
/// with it.
///
/// Contract v1 (the Note web editor implements the page half; keep them in
/// step):
///
///     await window.webkit.messageHandlers.pingolinKeys.postMessage({op, ...})
///
///   op `openSealedKey`     {sealed}                          -> {key: b64 | null}
///   op `signShareWrap`     {senderUserId, recipientUserId,
///                           itemId, contentKeyVersion,
///                           wrappedKey}                      -> {signature: hex}
///   op `sealShareKey`      {contentKey, itemId, generation,
///                           senderUserId, recipientUserId,
///                           recipientSharingPublicKey,
///                           recipientSigningPublicKey,
///                           recipientKemPublicKey,
///                           kemKeySignature}                 -> {pqWrappedKey: b64, pqWrapSignature: hex}
///                                                               | {pqWrappedKey: null}
///   op `checkShareSeal`    {contentKey, seal, signature,
///                           signer, senderUserId, itemId,
///                           generation}                      -> {verdict: 'same' | 'another' | 'aside'}
///   op `previousVaultKeys` {}                                -> {keys: [b64]}
///   op `keptTrust`         {v: 1, account}                   -> {v: 1, account, state: 'copy',
///                                                                 pins, floors, owners}
///                                                               | {v: 1, account, state: 'none'}
///                                                               | {v: 1, state: 'unreadable'}
///   op `keepTrust`         {v: 1, account, pins, floors,
///                           owners}                          -> {v: 1, state: 'kept'}
///   op `takeSeals`         {v: 1, account}                   -> {v: 1, account, state: 'seals',
///                                                                 seals: [{user_id, sharing_public_key,
///                                                                          signing_public_key, sealed_at}]}
///                                                               | {v: 1, account, state: 'none'}
///                                                               | {v: 1, account, state: 'unreadable'}
///   op `clearSeals`        {v: 1, account, upTo: ms}         -> {v: 1, account, state: 'cleared'}
///
/// `keptTrust` and `keepTrust` are kept trust (the page's lib/keptTrust.ts, the
/// Android app's KeptWebTrustChannel): the account is the signed-in one in its
/// one canonical form or the request is refused, each blob is a string or null,
/// and the marker's `version` stays 1; the page leaves bridge mode for
/// anything else. `takeSeals` and `clearSeals` hand the page the keys this
/// phone sealed finished invitations to while the page was not running
/// (`InvitationFinisher`, `SealStore`): the page folds them into its pins,
/// keeps, then lets go of them up to the newest it folded. Taking deletes
/// nothing, and a clear lets go only of the seals the copy of the pins the page
/// last kept shows folded: their person pinned at the seal's two keys, or a
/// conflict. Same account rule.
///
/// The copy of the page's pins the finisher reads (`KeptPinsMirror`) is only
/// ever one a keep made after the page's latest adopt: every `keptTrust`,
/// answered or refused, drops it first (a page whose adopt got no answer in
/// time sends no keeps that session, and would leave an older copy behind its
/// own pins), a `keepTrust` that fails drops it, and one that lands writes it.
///
/// A request the bridge cannot serve rejects with one of `Failure`'s messages.
/// Every op is scoped to what Note needs and no more:
///  - `openSealedKey` opens only a libsodium sealed box addressed to this
///    account and returns only a 32-byte result: a Note share's content key.
///    Track's circle-key wraps are a different construction (ephemeral X25519 →
///    BLAKE3 → XChaCha20-Poly1305 with a random nonce) that a sealed-box open
///    cannot decrypt, so this is not a way into Track.
///  - `signShareWrap` never signs caller-chosen bytes: the SDK builds the
///    canonical `pingolin.sig.v1.note_share_invite` input from the fields, and
///    the sender must be the signed-in account.
///  - `sealShareKey` (post-quantum) seals a 32-byte content key the page
///    already holds to the recipient's X-Wing key and signs only the
///    canonical `pingolin.sig.v1.note_share_invite.xwing` digest over that
///    seal, which the SDK builds itself; only to a key the recipient's own
///    account statement vouches for under the signing key the page pinned
///    for them (no seal otherwise, which is an answer). Same sender rule as
///    `signShareWrap`.
///  - `checkShareSeal` (post-quantum) says what a share's X-Wing seal holds
///    against the content key the page opened: the same key, another key (the
///    page refuses the share), or set aside. The account's root stays in the
///    SDK; only the verdict comes back, for a seal addressed to the signed-in
///    account.
///  - `previousVaultKeys` returns derived vault keys only, never the recovered
///    private keys they come from.
enum WebKeyBridge {
    static let handlerName = "pingolinKeys"
    static let version = 1

    /// Where key material comes from. Production reads the Keychain (`live`);
    /// tests inject their own.
    struct KeySource {
        var sharingPrivateKeyBase64: () -> String?
        var signingSeedBase64: () -> String?
        var userId: () -> String?
        var previousVaultKeys: () async -> [String]
        /// Kept trust: this account's copy, and keeping one.
        var keptTrust: (String) async -> KeptWebTrustStore.Kept = { _ in .unreadable }
        var keepTrust: (String, String?, String?, String?) async -> Bool = { _, _, _, _ in false }
        /// The seals: this account's, and letting go of those up to a time (ms).
        var takeSeals: (String) async -> SealRead = { _ in .unreadable }
        var clearSeals: (String, Double) async -> Bool = { _, _ in false }
        /// No copy of this account's pins for the finisher until a keep lands.
        var dropKeptPins: (String) async -> Void = { _ in }
        /// What a share's X-Wing seal says about the key its box opened to: "same",
        /// "another" or "aside", with this account's root, which never leaves the SDK.
        var checkShareSeal: (ShareSealCheck) -> String = { _ in "aside" }
        /// Seals alone: a share's content key from its seal when it has no box, with this
        /// account's root or a restored earlier one, which never leave the SDK; nil for anything else.
        var openShareSeal: (ShareSealCheck) -> Data? = { _ in nil }
        /// The ML-DSA half of a seal's signature (seal base64, sender, recipient, item,
        /// generation, the recipient's X-Wing key hex), by this account's root, which never leaves
        /// the SDK; nil without one, and the seal goes with its Ed25519 half alone.
        var sealHalf: (String, String, String, String, UInt32, String) -> String? = { _, _, _, _, _, _ in nil }
    }

    /// The fields of a `checkShareSeal`, the recipient being the signed-in account.
    struct ShareSealCheck: Equatable {
        var contentKey: Data
        var seal: String
        var signature: String
        var signer: String
        var sender: String
        var recipient: String
        var itemId: String
        var generation: UInt32
        /// The seal signature's ML-DSA half and the sender's ML-DSA key as the page pinned
        /// it, both hex; with either missing, the Ed25519 half decides.
        var mldsaSignature: String? = nil
        var signerMldsa: String? = nil
    }

    enum Failure: String, Error {
        case originNotAllowed = "origin not allowed"
        case signedOut = "signed out"
        case invalidRequest = "invalid request"
        case unknownOp = "unknown op"
        case signingUnavailable = "signing unavailable"
        case senderMismatch = "sender mismatch"
        case notThisAccount = "not this account"
        case notKept = "not kept"
        case notCleared = "not cleared"
    }

    static let live = KeySource(
        sharingPrivateKeyBase64: { KeychainService.shared.getString(for: .sharingPrivateKey) },
        signingSeedBase64: { KeychainService.shared.getString(for: .signingPrivateKey) },
        userId: { KeychainService.shared.getString(for: .userId) },
        previousVaultKeys: {
            await previousVaultKeys(from: .shared, pageAsked: { await IdentityRecheck.shared.pageAsked() })
        },
        keptTrust: { await KeptWebTrustStore.shared.get($0) },
        keepTrust: { await KeptWebTrustStore.shared.keep($0, pins: $1, floors: $2, owners: $3) },
        takeSeals: { SealStore.appGroup()?.read($0) ?? .unreadable },
        clearSeals: { account, upTo in
            guard let files = FinisherFiles.appGroup() else { return false }
            return await SealStore(files: files, lock: AppGroupLock.seals())
                .clear(account, upTo: upTo, pins: KeptPinsMirror.pins(account, in: files))
        },
        dropKeptPins: { await KeptWebTrustStore.shared.dropPinsCopy($0) },
        checkShareSeal: { c in
            SDKCrypto.cryptoManager.checkNoteShareSeal(
                contentKey: c.contentKey, sealBase64: c.seal, signatureHex: c.signature, signerHex: c.signer,
                senderUserId: c.sender, recipientUserId: c.recipient, itemId: c.itemId, generation: c.generation,
                pqWrapSignatureMldsaHex: c.mldsaSignature, signerMldsaPubkeyHex: c.signerMldsa)
        },
        openShareSeal: { c in
            SDKCrypto.cryptoManager.openNoteShareSeal(
                sealBase64: c.seal, signatureHex: c.signature, signerHex: c.signer,
                senderUserId: c.sender, recipientUserId: c.recipient, itemId: c.itemId, generation: c.generation,
                pqWrapSignatureMldsaHex: c.mldsaSignature, signerMldsaPubkeyHex: c.signerMldsa)
        },
        sealHalf: { seal, sender, recipient, item, generation, kem in
            SDKCrypto.cryptoManager.noteShareSealMldsaHalf(
                sealBase64: seal, senderUserId: sender, recipientUserId: recipient, itemId: item,
                generation: generation, recipientKemPubkeyHex: kem)
        }
    )

    /// A seal check's ML-DSA fields from the page, both or neither: the half (3309 bytes) and
    /// the sender's pinned ML-DSA key (1952 bytes), hex. Anything else is nothing, and the
    /// Ed25519 half decides.
    static func mldsaFields(_ request: [String: Any]) -> (signature: String, signer: String)? {
        guard let half = request["mldsaSignature"] as? String, InvitationFinisher.isHex(half, length: 6618),
              let signer = request["signerMldsa"] as? String, InvitationFinisher.isHex(signer, length: 3904)
        else { return nil }
        return (half.lowercased(), signer.lowercased())
    }

    /// The page's op `previousVaultKeys`. The first call of a session is the
    /// start-up load. The page asks again only when it comes back with notes
    /// still locked: that is the locked signal this app lacks for notes it
    /// never cached, so a repeat call runs the gated re-check: at most one
    /// GET per window, however often the page asks. The load may await the
    /// network: if a sign-out or account switch happened meanwhile, hand the
    /// page nothing rather than what is now the next account's (the rule for
    /// every key load that awaits the network).
    static func previousVaultKeys(
        from loader: PreviousIdentityLoader,
        pageAsked: (@MainActor () async -> Void)?
    ) async -> [String] {
        let before = loader.currentGeneration
        let asksAgain = loader.isLoaded
        await loader.ensureLoaded()
        if asksAgain, let pageAsked { await pageAsked() }
        guard loader.currentGeneration == before else { return [] }
        return loader.vaultKeys()
    }

    /// Only the main frame of exactly `origin` (scheme, host, effective port)
    /// may use the bridge. WKScriptMessage reports the origin of the frame
    /// that actually sent the message, which the page cannot forge.
    static func isAllowed(isMainFrame: Bool, scheme: String, host: String, port: Int, origin: String) -> Bool {
        guard isMainFrame,
              let expected = URLComponents(string: origin),
              let expectedScheme = expected.scheme?.lowercased(),
              let expectedHost = expected.host?.lowercased()
        else { return false }
        let defaultPort = expectedScheme == "https" ? 443 : (expectedScheme == "http" ? 80 : -1)
        let expectedPort = expected.port ?? defaultPort
        let actualPort = port == 0 ? defaultPort : port
        return scheme.lowercased() == expectedScheme
            && host.lowercased() == expectedHost
            && actualPort == expectedPort
    }

    /// Serve one request. `body` is what the page posted.
    static func handle(_ body: Any, keys: KeySource) async -> Result<[String: Any], Failure> {
        guard let request = body as? [String: Any], let op = request["op"] as? String else {
            return .failure(.invalidRequest)
        }
        guard keys.userId() != nil, let sharingPriv = keys.sharingPrivateKeyBase64() else {
            return .failure(.signedOut)
        }
        switch op {
        case "openSealedKey":
            guard let sealed = request["sealed"] as? String, sealed.count <= 4096,
                  Data(base64Encoded: sealed) != nil,
                  let priv = Data(base64Encoded: sharingPriv), priv.count == 32
            else { return .failure(.invalidRequest) }
            // Not opening is an answer, not an error: same contract as the
            // page's own unwrapContentKeyFromSender returning null.
            guard let key = PingolinNoteSDK.openSeal(wrappedB64: sealed, privateKey: priv), key.count == 32 else {
                return .success(["key": NSNull()])
            }
            return .success(["key": key.base64EncodedString()])

        case "signShareWrap":
            guard let sender = request["senderUserId"] as? String,
                  let recipient = request["recipientUserId"] as? String,
                  let itemId = request["itemId"] as? String,
                  let wrapped = request["wrappedKey"] as? String,
                  Data(base64Encoded: wrapped) != nil,
                  let version = uint32(request["contentKeyVersion"])
            else { return .failure(.invalidRequest) }
            guard let me = keys.userId(), sameUUID(sender, me) else { return .failure(.senderMismatch) }
            // 32-byte RFC 8032 seed normally; some accounts' blob held the
            // 64-byte seed||pub, which the SDK trims.
            guard let seedB64 = keys.signingSeedBase64(), let seed = Data(base64Encoded: seedB64),
                  seed.count == 32 || seed.count == 64
            else { return .failure(.signingUnavailable) }
            do {
                let signature = try PingolinNoteSDK.signNoteShareWrap(
                    secretSeed: seed,
                    params: NoteShareWrapParams(
                        // The page's own spelling of our id (checked equal to
                        // the signed-in account above), so the signed input is
                        // byte-for-byte what the page would have signed.
                        senderUserId: sender,
                        recipientUserId: recipient,
                        itemId: itemId,
                        contentKeyVersion: version,
                        wrappedKeyB64: wrapped
                    )
                )
                return .success(["signature": signature])
            } catch {
                return .failure(.invalidRequest)
            }

        case "sealShareKey":
            guard let keyB64 = request["contentKey"] as? String, keyB64.count <= 64,
                  let contentKey = Data(base64Encoded: keyB64), contentKey.count == 32,
                  let itemId = request["itemId"] as? String, itemId.count <= 64,
                  let generation = uint32(request["generation"]),
                  let sender = request["senderUserId"] as? String,
                  let recipient = request["recipientUserId"] as? String, recipient.count <= 64,
                  let sharing = request["recipientSharingPublicKey"] as? String,
                  InvitationFinisher.isHex(sharing, length: 64),
                  let signing = request["recipientSigningPublicKey"] as? String,
                  InvitationFinisher.isHex(signing, length: 64),
                  let kem = request["recipientKemPublicKey"] as? String,
                  InvitationFinisher.isHex(kem, length: 2432),
                  let statement = request["kemKeySignature"] as? String,
                  InvitationFinisher.isHex(statement, length: 128)
            else { return .failure(.invalidRequest) }
            guard let me = keys.userId(), sameUUID(sender, me) else { return .failure(.senderMismatch) }
            guard let seedB64 = keys.signingSeedBase64(), let seed = Data(base64Encoded: seedB64),
                  seed.count == 32 || seed.count == 64
            else { return .failure(.signingUnavailable) }
            // Not sealing is an answer, as for the page's own sealShareContentKey: the
            // classical box then goes alone.
            guard let sealed = PingolinNoteSDK.sealNoteShareContentKey(
                contentKey: contentKey, itemId: itemId, generation: generation,
                // The page's own spelling of our id, as in `signShareWrap`.
                senderUserId: sender, recipientUserId: recipient,
                recipientSharingPubkeyHex: sharing.lowercased(), recipientSigningPubkeyHex: signing.lowercased(),
                recipientKemPubkeyHex: kem.lowercased(), kemStatementSignatureHex: statement.lowercased(),
                secretSeed: seed)
            else { return .success(["pqWrappedKey": NSNull()]) }
            // The signature's ML-DSA half, by this account's root, when it makes one.
            let half = keys.sealHalf(sealed.pqWrappedKeyB64, sender, recipient, itemId, generation, kem.lowercased())
            return .success([
                "pqWrappedKey": sealed.pqWrappedKeyB64,
                "pqWrapSignature": sealed.pqWrapSignatureHex,
                "pqWrapSignatureMldsa": half.map { $0 as Any } ?? NSNull(),
            ])

        case "checkShareSeal":
            guard let keyB64 = request["contentKey"] as? String, keyB64.count <= 64,
                  let contentKey = Data(base64Encoded: keyB64), contentKey.count == 32,
                  let seal = request["seal"] as? String, seal.count <= 4096, Data(base64Encoded: seal) != nil,
                  let signature = request["signature"] as? String, InvitationFinisher.isHex(signature, length: 128),
                  let signer = request["signer"] as? String, InvitationFinisher.isHex(signer, length: 64),
                  let sender = request["senderUserId"] as? String, sender.count <= 64,
                  let itemId = request["itemId"] as? String, itemId.count <= 64,
                  let generation = uint32(request["generation"])
            else { return .failure(.invalidRequest) }
            guard let me = keys.userId() else { return .failure(.signedOut) }
            let mldsa = Self.mldsaFields(request)
            let verdict = keys.checkShareSeal(ShareSealCheck(
                contentKey: contentKey, seal: seal, signature: signature.lowercased(), signer: signer.lowercased(),
                sender: sender, recipient: me, itemId: itemId, generation: generation,
                mldsaSignature: mldsa?.signature, signerMldsa: mldsa?.signer))
            return .success(["verdict": ["same", "another"].contains(verdict) ? verdict : "aside"])

        case "openShareSeal":
            // Seals alone: a share whose key is only the seal, addressed to the signed-in
            // account, opened under the signer the page names (its pin, or the directory's key at
            // a first contact). The key goes to the page, as the box ops give it.
            guard let seal = request["seal"] as? String, seal.count <= 4096, Data(base64Encoded: seal) != nil,
                  let signature = request["signature"] as? String, InvitationFinisher.isHex(signature, length: 128),
                  let signer = request["signer"] as? String, InvitationFinisher.isHex(signer, length: 64),
                  let sender = request["senderUserId"] as? String, sender.count <= 64,
                  let itemId = request["itemId"] as? String, itemId.count <= 64,
                  let generation = uint32(request["generation"])
            else { return .failure(.invalidRequest) }
            guard let me = keys.userId() else { return .failure(.signedOut) }
            let mldsa = Self.mldsaFields(request)
            let opened = keys.openShareSeal(ShareSealCheck(
                contentKey: Data(), seal: seal, signature: signature.lowercased(), signer: signer.lowercased(),
                sender: sender, recipient: me, itemId: itemId, generation: generation,
                mldsaSignature: mldsa?.signature, signerMldsa: mldsa?.signer))
            guard let opened, opened.count == 32 else { return .success(["key": NSNull()]) }
            return .success(["key": opened.base64EncodedString()])

        case "previousVaultKeys":
            return .success(["keys": await keys.previousVaultKeys()])

        case "keptTrust", "keepTrust":
            return await keptTrust(op, request, keys: keys)

        case "takeSeals", "clearSeals":
            return await seals(op, request, keys: keys)

        default:
            return .failure(.unknownOp)
        }
    }

    /// Kept trust (the page's keptTrust.ts), and the copy of the pins the
    /// finisher reads: an adopt drops it before it is answered, whatever the
    /// answer or the refusal; a keep that is refused or not kept drops it (one
    /// that is kept has written it).
    private static func keptTrust(_ op: String, _ request: [String: Any],
                                  keys: KeySource) async -> Result<[String: Any], Failure> {
        let signedIn = CanonicalId.of(keys.userId())
        if op == "keptTrust", let signedIn { await keys.dropKeptPins(signedIn) }
        let result = await keptTrustAnswer(op, request, keys: keys)
        if op == "keepTrust", case .failure = result, let signedIn { await keys.dropKeptPins(signedIn) }
        return result
    }

    /// Kept trust (the page's keptTrust.ts). Only for the signed-in
    /// account, named in its one form in every reply; a refusal is a rejection,
    /// which the page reads as no answer.
    private static func keptTrustAnswer(_ op: String, _ request: [String: Any],
                                        keys: KeySource) async -> Result<[String: Any], Failure> {
        guard let v = request["v"] as? NSNumber, CFGetTypeID(v) != CFBooleanGetTypeID(), v.doubleValue == 1 else {
            return .failure(.invalidRequest)
        }
        guard let me = CanonicalId.of(keys.userId()),
              let asked = request["account"] as? String, CanonicalId.of(asked) == me
        else { return .failure(.notThisAccount) }
        if op == "keptTrust" {
            switch await keys.keptTrust(me) {
            case .copy(let pins, let floors, let owners):
                return .success(["v": 1, "account": me, "state": "copy",
                                 "pins": pins ?? NSNull(), "floors": floors ?? NSNull(), "owners": owners ?? NSNull()])
            case .none:
                return .success(["v": 1, "account": me, "state": "none"])
            case .unreadable:
                return .success(["v": 1, "state": "unreadable"])
            }
        }
        var blobs: [String?] = []
        for name in KeptWebTrustStore.blobNames {
            switch request[name] {
            case nil, is NSNull: blobs.append(nil)
            case let blob as String: blobs.append(blob)
            default: return .failure(.invalidRequest)
            }
        }
        guard await keys.keepTrust(me, blobs[0], blobs[1], blobs[2]) else { return .failure(.notKept) }
        return .success(["v": 1, "state": "kept"])
    }

    /// The seals (the page's lib/keptTrust.ts `takeShellSeals`). Only for the
    /// signed-in account, named in its one form in every reply; a refusal is a
    /// rejection, which the page reads as no answer.
    private static func seals(_ op: String, _ request: [String: Any],
                              keys: KeySource) async -> Result<[String: Any], Failure> {
        guard let v = request["v"] as? NSNumber, CFGetTypeID(v) != CFBooleanGetTypeID(), v.doubleValue == 1 else {
            return .failure(.invalidRequest)
        }
        guard let me = CanonicalId.of(keys.userId()),
              let asked = request["account"] as? String, CanonicalId.of(asked) == me
        else { return .failure(.notThisAccount) }
        if op == "takeSeals" {
            switch await keys.takeSeals(me) {
            case .seals(let seals) where !seals.isEmpty:
                return .success(["v": 1, "account": me, "state": "seals", "seals": seals.map(\.json)])
            case .seals, .none:
                return .success(["v": 1, "account": me, "state": "none"])
            case .unreadable:
                return .success(["v": 1, "account": me, "state": "unreadable"])
            }
        }
        guard let upTo = request["upTo"] as? NSNumber, CFGetTypeID(upTo) != CFBooleanGetTypeID(),
              upTo.doubleValue.isFinite, upTo.doubleValue >= 0
        else { return .failure(.invalidRequest) }
        guard await keys.clearSeals(me, upTo.doubleValue) else { return .failure(.notCleared) }
        return .success(["v": 1, "account": me, "state": "cleared"])
    }

    /// A JS number that is an integer in 0...UInt32.max (never a boolean).
    private static func uint32(_ value: Any?) -> UInt32? {
        guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return nil }
        let d = n.doubleValue
        guard d.isFinite, d >= 0, d <= Double(UInt32.max), d == d.rounded() else { return nil }
        return UInt32(d)
    }

    /// UUIDs compare with or without hyphens, in any case (as `uuidToBytes` reads them).
    private static func sameUUID(_ a: String, _ b: String) -> Bool {
        a.replacingOccurrences(of: "-", with: "").lowercased()
            == b.replacingOccurrences(of: "-", with: "").lowercased()
    }
}

/// WebKit adapter: origin gate, then `WebKeyBridge.handle`.
final class WebKeyBridgeHandler: NSObject, WKScriptMessageHandlerWithReply {
    private let origin: String
    private let keys: WebKeyBridge.KeySource

    init(origin: String, keys: WebKeyBridge.KeySource = WebKeyBridge.live) {
        self.origin = origin
        self.keys = keys
    }

    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage,
        replyHandler: @escaping (Any?, String?) -> Void
    ) {
        let frame = message.frameInfo
        let so = frame.securityOrigin
        guard WebKeyBridge.isAllowed(isMainFrame: frame.isMainFrame, scheme: so.protocol,
                                     host: so.host, port: so.port, origin: origin)
        else {
            replyHandler(nil, WebKeyBridge.Failure.originNotAllowed.rawValue)
            return
        }
        let body = message.body
        Task { @MainActor in
            switch await WebKeyBridge.handle(body, keys: keys) {
            case .success(let reply): replyHandler(reply, nil)
            case .failure(let failure): replyHandler(nil, failure.rawValue)
            }
        }
    }
}
