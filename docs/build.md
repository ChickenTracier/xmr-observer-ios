# Build, sign, and test

[简体中文](../README.md) · [English](../README.en.md)

## Local builds

Install Xcode with an iOS simulator runtime and XcodeGen on macOS. The app and widget are generated from [ios/project.yml](../ios/project.yml) and target iOS/iPadOS 18 or later.

```sh
brew install xcodegen
cd ios
xcodegen generate
xcodebuild -scheme XMRObserver \
  -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
```

## Install on a device · 真机签名

1. In `ios/project.yml`, set the app's `PRODUCT_BUNDLE_IDENTIFIER` to an ID registered to your Apple Developer team. Set the widget ID to that app ID plus a suffix, such as `.widgets`.
2. Register an App Group with your Apple Developer team, assign both identifiers to it, and set `APP_GROUP` in `ios/project.yml` to that group. The widget reads snapshots from this shared container.
3. Generate the project again. In Xcode, open `ios/XMRObserver.xcodeproj` and select the same team in **Signing & Capabilities** for **XMRObserver** and **XMRWidgets**. Use Xcode automatic signing or matching provisioning profiles for both targets.
4. Select a connected device and run the **XMRObserver** scheme. After launch, request notification permission from **Settings**. For TestFlight or App Store distribution, archive the signed targets with an Apple Developer Program team and distribute from Xcode Organizer.

真机安装前，需在 Apple Developer 为 App 和 Widget 注册标识符，给两者关联同一个 App Group，并修改 `ios/project.yml` 中对应的三个值。重新生成工程后，在两个目标的 **Signing & Capabilities** 里选同一个团队。CI 提供的 IPA 面向 arm64 真机，里面的 App 和 Widget 都需要匹配的签名与描述文件。

## Run tests

From the repository root, run `scripts/test.sh` (or `swift test --package-path ios`) with Swift 6 on macOS or Linux. The core tests cover exact payout accounting, statistics, chart buckets, and parsing. Test addresses and financial fixtures are synthetic.

To run XCTest in Xcode, select an installed iPhone simulator and use **Product → Test**. The UI suite checks onboarding, Dashboard refresh, wallet switching and preferences, and the Activity and Analytics chart views.

On GitHub, **Build IPA** runs on pushes to `main` and can be dispatched manually. Download `XMRObserver-unsigned-IPA` from the run's artifacts. **Tests** runs on pull requests and can be dispatched independently. It uploads the XCTest result bundle.

Once a build triggered by a push to `main` succeeds, it publishes a Nightly prerelease. Each tag contains the commit hash so you can match the unsigned IPA and its SHA-256 checksum to the source.
