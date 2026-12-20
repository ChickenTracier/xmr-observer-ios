# XMR Observer

简体中文 · [English](README.en.md)

挖 Monero 时，想知道上次什么时候出份额、这周到账多少，不一定要开电脑。XMR Observer 是给 P2Pool 矿工用的 iPhone 和 iPad 应用。填一个公开钱包地址，就能查看 Main、Mini 和 Nano 的份额、付款和 PPLNS 状态。App 直接访问 P2Pool Observer 和 XMRvsBeast 的公开接口，历史记录保存在设备上，无需部署服务。

## 从钱包地址开始

首次打开，粘贴公开地址，点**开始监控**。以后可以在**设置 → 添加或切换钱包**关注其他地址，起一个自己认得出的昵称。在仪表盘顶部下拉会刷新当前钱包。点开任一侧链卡片，可以看活跃份额、PPLNS 奖励占比、算力和出块历史。

- **动态**查付款与份额明细，支持按侧链、事件和日期筛选，付款可导出 CSV 或 JSON。
- **分析**把观测数据和模型估计放在一起。可比较份额数、XMR 收入和估算算力，按需开关指标。
- **抽奖**展示 XMRvsBeast 的公开轮次以及接口返回的登记、历史和日志信息。
- **钱包偏好**可以为每个地址分别设置通知预设、阈值和免打扰时段，也可以填写算力和电费，用于估算。主屏幕小组件可显示收入、活跃份额、最近付款或 PPLNS 状态。

App 只接收公开地址。观测付款是公开链上输出，钱包余额无法从这些数据得出。PPLNS 的下一块奖励是估算，数据缺失时会标注。通知在本地生成，iOS 决定何时允许 App 后台刷新，因此提醒可能晚于事件发生。[分析模型](docs/analysis.md) · [上游 API 契约](docs/upstream.md)

## 构建和安装

最低支持 **iOS / iPadOS 18**。在 Mac 上安装 Xcode（CI 使用 Xcode 27）和 XcodeGen，然后生成工程。

```sh
brew install xcodegen
cd ios
xcodegen generate
open XMRObserver.xcodeproj
```

在 Xcode 里选 **XMRObserver** scheme 和一个 iPhone 或 iPad 模拟器即可运行。装真机需要为 App 和 Widget 配置同一团队的 Apple 签名和 App Group。[真机签名与测试](docs/build.md)

GitHub Actions 将真机打包和测试分开。**Build IPA** 生成未签名的 arm64 Release IPA，**Tests** 跑 Swift 核心测试和 iOS 模拟器测试。[Build IPA](https://github.com/ChickenTracier/xmr-observer-ios/actions/workflows/build-ipa.yml) · [Tests](https://github.com/ChickenTracier/xmr-observer-ios/actions/workflows/tests.yml)

每次推送到 `main`，构建成功后会在 **Releases** 发布一个 Nightly 预发布，附上对应提交的 IPA 和 SHA-256 校验文件。[Nightly](https://github.com/ChickenTracier/xmr-observer-ios/releases)

## 许可证

项目采用 **MITNC-1.0（MIT + NO CLAUDE）**，具体条款见 [LICENSE](LICENSE)。
