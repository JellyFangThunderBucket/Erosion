# Build and sideload CHROMATIK

CHROMATIK is a native SwiftUI application. The Xcode project, shared scheme, and bundle identifier retain their Erosion names for compatibility with existing builds. The installed app displays **CHROMATIK**.

## Build an unsigned IPA

On macOS, use Xcode 27 with the iOS SDK installed, then run these commands from the repository root.

```sh
xcodebuild -version
xcrun --sdk iphoneos --show-sdk-version
swift test
bash ipabuild.sh
```

The release artifact is `CHROMATIK.ipa`. Use `bash ipabuild.sh --debug` for `CHROMATIK.debug.ipa`. The script uses the shared `Erosion` scheme, builds for a physical iOS device, and packages `Payload/Erosion.app`. The package contains neither a provisioning profile nor a code signature.

The **CHROMATIK unsigned IPA** workflow runs on GitHub’s `xcode-27` macOS runner. After a successful run, download **CHROMATIK-unsigned-IPA** from the run’s Artifacts section and extract `CHROMATIK.ipa`.

## Install on an iPhone

1. Open the extracted IPA in a sideloading tool such as AltStore Classic or Sideloadly and select your connected iPhone.
2. Follow that tool’s Apple ID, provisioning, and installation prompts. Your Apple ID and signing material belong in the tool’s local setup.
3. If iOS requests Developer Mode or developer trust, follow the on-device Settings prompt and launch CHROMATIK.

Use the same signing identity and bundle identifier as an existing installation if you intend to upgrade in place. Export your work before changing sideloading accounts or identifiers since iOS can create a separate app container. Signing and the iOS build both affect the availability of legacy Erosion customization features. The app evaluates compatibility at runtime.

The deployment target remains iOS 26.0. iOS 27.0 on iPhone18,2 is an intended physical-device verification configuration. Confirm app launch and file import on that configuration before evaluating any existing device-specific customization workflows.

## Run the portable tests

`swift test` uses the root Swift package to test the same portable services referenced by the iOS app. It requires Swift 6.2 or newer. Linux also requires the system libarchive development library, for example `libarchive-dev` on Debian or Ubuntu. Linux can run the portable tests, while the SwiftUI app and IPA require Xcode on macOS.
