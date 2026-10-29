# Pingolin Note for iOS

The code of the iOS app. The servers aren't included. The editor is the
[web app](https://github.com/pingolindev/note-web-public).

## Build

Needs Xcode 26, [XcodeGen](https://github.com/yonaskolb/XcodeGen), `protoc` and
Rust. Two more repositories go beside this one, under these names:

```sh
git clone https://github.com/pingolindev/mobile-sdk-public.git ../mobile-sdk
git clone https://github.com/pingolindev/pingolin-crypto-public.git ../pingolin-crypto
rustup target add aarch64-apple-ios aarch64-apple-ios-sim x86_64-apple-ios

MOBILE_SDK_REPO=../mobile-sdk ./build-ios.sh
xcodegen generate
xcodebuild -project Note.xcodeproj -scheme Note \
    -destination 'platform=iOS Simulator,name=iPhone 17' test
```

## Contributing and security

One snapshot per release, tagged with its version. Development happens
elsewhere, so there are no pull requests or issues here.

Report security problems to **security@mail.pingolin.com**, not in public.

## Licence

GNU General Public License, version 3 or later: [LICENSE](LICENSE). Bundled
components have their own: [THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md),
and for the Rust code
[THIRD_PARTY_LICENSES-mobile-sdk.md](Sources/PingolinNoteSDK/THIRD_PARTY_LICENSES-mobile-sdk.md).

The Pingolin name and logos are trademarks of Pingolin LLC, not covered by the
licence. A modified version you distribute must not use them.
