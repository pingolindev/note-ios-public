import Foundation
import os
import PingolinNoteSDK

/// The pass that pins contacts' ML-DSA keys (post-quantum signatures) beside the keys
/// pinned for them, after an inbox refresh.
///
/// It asks `/users/public-keys` with include_mldsa only about contacts pinned here with no ML-DSA
/// key yet, each at most once an hour in a process (a contact who never published one would
/// otherwise be asked about on every refresh): about 10 KB of hex a contact. Each key goes through
/// `SenderKeyPinStore.pinMldsa`, which takes it only beside a matching pin and only when the
/// statement verifies with the pinned signing key (the SDK's verifyAccountPqKeys). Nothing here
/// fails the refresh: a refusal or a failure waits for the next one.
final class ContactMlDsaPinPass {
    struct Contact: Equatable {
        let userId: String
        let email: String
    }

    struct Outcome: Equatable {
        var asked: [String] = []
        var pinned: [String] = []
        var matched: [String] = []
        /// Another key than the one pinned: refused, the pinned key stays.
        var changed: [String] = []
        var refused: [String] = []
    }

    static let askInterval: TimeInterval = 60 * 60
    /// At most this many addresses a lookup (the endpoint refuses more).
    static let lookupMax = 100

    static let shared = ContactMlDsaPinPass(
        lookup: { try await APIService.shared.lookupPublicKeys(emails: $0, includeMldsa: true).users },
        pinned: { try SenderKeyPinStore.shared.getPinned($0) },
        pin: { id, entry, sharing, signing, kem, mldsa, ed25519, mldsaSignature in
            try SenderKeyPinStore.shared.pinMldsa(
                ownerId: id, signingPubHex: signing, sharingPubHex: sharing, mldsaPubHex: mldsa
            ) { pinnedSigning in
                SDKCrypto.cryptoManager.verifyAccountPqKeys(
                    userId: id, sharingPubkeyHex: sharing, signingPubkeyHex: pinnedSigning, kemPubkeyHex: kem,
                    mldsaPubkeyHex: mldsa, pqKeysSignatureHex: ed25519, pqKeysMldsaSignatureHex: mldsaSignature)
            }
        })

    typealias Lookup = ([String]) async throws -> [PublicKeyLookupEntry]
    typealias Pinned = (String) throws -> SenderKeyPinStore.PinRecord?
    /// id, the entry, then its sharing, signing, X-Wing and ML-DSA keys and the statement's two signatures.
    typealias Pin = (String, PublicKeyLookupEntry, String, String, String, String, String, String) throws -> SenderKeyPinStore.MlDsaPinState

    private let lookup: Lookup
    private let pinned: Pinned
    private let pin: Pin
    private let now: () -> Date
    private var asked: [String: Date] = [:]
    private let lock = NSLock()
    private static let log = Logger(subsystem: "com.pingolin.note", category: "mldsa")

    init(lookup: @escaping Lookup, pinned: @escaping Pinned, pin: @escaping Pin, now: @escaping () -> Date = Date.init) {
        self.lookup = lookup
        self.pinned = pinned
        self.pin = pin
        self.now = now
    }

    @discardableResult
    func run(contacts: [Contact]) async -> Outcome {
        var outcome = Outcome()
        var byId: [(id: String, email: String)] = []
        for c in contacts {
            guard let id = CanonicalId.of(c.userId), !byId.contains(where: { $0.id == id }) else { continue }
            guard let pin = try? pinned(id), pin.signingPubHex != SenderKeyPinStore.conflictKeyHex,
                  pin.mldsaPubHex == nil else { continue }
            let due: Bool = lock.withLock {
                if let last = asked[id], now().timeIntervalSince(last) < Self.askInterval { return false }
                return true
            }
            if due { byId.append((id, c.email)) }
        }
        guard !byId.isEmpty else { return outcome }
        lock.withLock { for c in byId { asked[c.id] = now() } }
        outcome.asked = byId.map(\.id)
        var done = Set<String>()
        for start in stride(from: 0, to: byId.count, by: Self.lookupMax) {
            let batch = Array(byId[start..<min(start + Self.lookupMax, byId.count)])
            let askedHere = Set(batch.map { $0.email.lowercased() })
            let entries: [PublicKeyLookupEntry]
            do {
                entries = try await lookup(batch.map(\.email))
            } catch {
                Self.log.notice("contacts' ML-DSA keys not read: \(String(describing: error), privacy: .public)")
                continue
            }
            for e in entries {
                guard let raw = e.userId, let id = CanonicalId.of(raw), !done.contains(id),
                      askedHere.contains(e.email.lowercased()),
                      batch.first(where: { $0.id == id })?.email.lowercased() == e.email.lowercased() else { continue }
                done.insert(id)
                guard let sharing = e.sharingPublicKey, let signing = e.signingPublicKey, let kem = e.kemPublicKey,
                      let mldsa = e.mldsaPublicKey, let ed25519 = e.pqKeysSignature,
                      let mldsaSignature = e.pqKeysMldsaSignature else { continue }
                do {
                    switch try pin(id, e, sharing, signing, kem, mldsa, ed25519, mldsaSignature) {
                    case .newPinning: outcome.pinned.append(id)
                    case .matched: outcome.matched.append(id)
                    case .changed:
                        outcome.changed.append(id)
                        Self.log.error("\(id, privacy: .public)'s ML-DSA key differs from the one pinned; the pinned one stays")
                    }
                } catch {
                    outcome.refused.append(id)
                    Self.log.notice("ML-DSA key of \(id, privacy: .public) not pinned: \(String(describing: error), privacy: .public)")
                }
            }
        }
        return outcome
    }
}
