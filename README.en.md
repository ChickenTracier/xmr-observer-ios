# XMR Observer

[简体中文](README.md) · English

Want to check when your miner last found a share or how much P2Pool paid out this week? XMR Observer puts that on your iPhone or iPad. Add a public Monero address to follow shares, payouts, and PPLNS status across Main, Mini, and Nano. The app talks directly to the public P2Pool Observer and XMRvsBeast APIs and keeps its history on your device.

## Start with a wallet address

Paste a public address and tap **Monitor wallet**. To follow more addresses, open **Settings → Add or switch wallet** and give each one a nickname if you like. Pull down on the Dashboard to refresh the current wallet. Tap a sidechain card for its active shares, PPLNS reward share, hashrate, and block history.

- **Activity** shows payment and share history. Filter by sidechain, event type, or date, and export payouts as CSV or JSON.
- **Analytics** compares observed and expected share counts and XMR revenue. You can choose which series to show and add an estimated hashrate chart.
- **Raffle** shows the public XMRvsBeast round and any registration information, history, and logs the provider returns.
- **Wallet preferences** gives each address its own notification presets, thresholds, quiet hours, and optional hashrate and electricity estimates. Home Screen widgets show revenue, active shares, the last payout, or PPLNS status.

The app asks only for a public address. Observed payouts are public on-chain outputs, and the next-block PPLNS reward is an estimate. Wallet balances are unavailable. Notifications are generated on the device and may arrive late because iOS schedules background refresh. [Analysis model](docs/analysis.md) · [Upstream API contracts](docs/upstream.md)

## Build and install

The app supports **iOS and iPadOS 18 or later**. On a Mac, install Xcode (CI uses Xcode 27) and XcodeGen, then generate the project.

```sh
brew install xcodegen
cd ios
xcodegen generate
open XMRObserver.xcodeproj
```

Choose the **XMRObserver** scheme and an iPhone or iPad simulator in Xcode. To install on a device, sign the app and widget with the same Apple team and App Group. [Device signing and tests](docs/build.md)

The GitHub Actions workflows run separately. **Build IPA** packages an unsigned arm64 release for iPhone and iPad, and **Tests** runs the Swift core suite and iOS simulator tests. [Build IPA](https://github.com/ChickenTracier/xmr-observer-ios/actions/workflows/build-ipa.yml) · [Tests](https://github.com/ChickenTracier/xmr-observer-ios/actions/workflows/tests.yml)

Every successful build after a push to `main` publishes a Nightly prerelease with the IPA and its SHA-256 checksum. [Nightly](https://github.com/ChickenTracier/xmr-observer-ios/releases)

## License

XMR Observer uses **MITNC-1.0 (MIT + NO CLAUDE)**. See [LICENSE](LICENSE) for the terms.
