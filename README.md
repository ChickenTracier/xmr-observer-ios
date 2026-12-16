# XMR Observer

原生 SwiftUI iPhone / iPad 监控应用。项目使用公开门罗币地址，支持 Main、Mini、Nano 和 Auto。应用不执行挖矿。界面提供英文和简体中文。

## iPhone 和 iPad

1. 在 Mac 安装 Xcode 16.4 或更新的受支持版本，启用至少一个 iOS 18 模拟器，并安装 XcodeGen（`brew install xcodegen`）。
2. 在仓库根目录运行以下命令。

   ```sh
   cd ios
   xcodegen generate
   xcodebuild -scheme XMRObserver -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
   open XMRObserver.xcodeproj
   ```

3. 在 Xcode 中运行 **XMRObserver** Scheme。进入 **设置 → 添加矿工**，填写公开地址并选择侧链。工具栏可切换矿工和刷新 Observer。
4. 在 **动态** 按侧链、事件类型及日期筛选数据并导出 CSV 或 JSON。**分析** 支持 24 小时、7、30、90 天及自定义区间。主屏幕可添加四种 Widget，显示当前选择的矿工最近一次同步的数据。

Auto 分开查询三个侧链，付款合计按 coinbase 交易 ID 和交易内部输出索引去重。指定自定义 HTTPS Observer 时，请选择一个具体侧链。应用会保留缓存及最后成功时间。历史付款初始加载 90 天，每次同步会按侧链高度继续回填份额。可验证的重组保留在历史中并从链上付款汇总扣除。

### 真机、签名和 Widget

- 在 `ios/project.yml` 将 App 和 Widget bundle ID 改成您团队拥有的 ID。Widget ID 必须以 App ID 加点开头。修改 `APP_GROUP`，重新执行 `xcodegen generate`。
- 在 Apple Developer 配置 App ID、Widget ID 及 App Group。两个 Target 关联同一个 App Group。在 Xcode 的 Signing & Capabilities 为两个 Target 选择同一团队，按需启用自动签名。App 需开启 Push Notifications 能力。
- 使用真机检查 App Group、后台刷新和本地通知。
- App Store / TestFlight 分发需要 Apple Developer Program 团队。模拟器构建可以使用无签名配置。

### 独立模式

应用直接查询公开 API，使用 SwiftData 存储付款、份额、池快照和事件。启用通知权限并为每个矿工选择类别与阈值。iOS 的 `BGAppRefreshTask` 由系统择机调度，刷新间隔和实时通知送达均无保证。检查缓存时间或手动刷新可确认当前可见数据的时间点。

## 测试

Linux 或 macOS 可运行 `scripts/test.sh` 检查 Swift 6 核心。GitHub Actions 构建 App 和 Widget，并运行 iOS 模拟器测试。

## 实现边界

- 抽奖页展示已核实的公共轮次字段、已核实的未注册响应和可读取的历史原文。服务器端资格、钱包中奖归属、失败抽签和奖励算力持续时间缺少已验证的成功响应契约，对应告警尚不可用。
- 付款金额是观察到的公开链上输出。成熟度按 Observer 链尖和共识解锁高度估算。应用无法读取钱包余额。
- 份额和付款的历史完整度受 Observer 索引范围、分页回填、重组查询范围及本地快照覆盖限制。统计报告将近似值、样本不足和缺失单独标注。详情见 [分析模型](docs/analysis.md)。
- App 和 Widget 已通过 Xcode 27.1 模拟器构建，iPhone 模拟器 XCTest 全部通过。
