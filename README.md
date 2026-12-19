# XMR Observer

原生 SwiftUI iPhone / iPad 监控应用。添加一个或多个公开门罗币地址，即可直接查询 Main、Mini 和 Nano 的份额、付款与 PPLNS 状态。界面提供英文和简体中文。

## iPhone 和 iPad

1. 在 Mac 安装 Xcode 16.4 或更新的受支持版本，启用至少一个 iOS 18 模拟器，并安装 XcodeGen（`brew install xcodegen`）。
2. 在仓库根目录运行以下命令。

   ```sh
   cd ios
   xcodegen generate
   xcodebuild -scheme XMRObserver -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
   open XMRObserver.xcodeproj
   ```

3. 在 Xcode 中运行 **XMRObserver** Scheme。首次启动输入公开地址并点击**开始监控**。新版 **Dashboard** 集中展示观测付款、活跃份额、历史图和侧链状态。点击侧链卡片查看 PPLNS 和矿池数据。可在**设置 → 添加或切换钱包**添加和切换公开地址，给每个地址指定本地昵称。没有本地昵称时优先显示 Observer 发布的别名。在 Dashboard 顶部下拉即可立即同步当前钱包，也可以使用**设置 → 数据刷新 → 刷新 Observer**。
4. **设置 → 钱包偏好**包含**钱包**、**通知**和**估算**。通知可选仅付款、付款和份额、仅份额、全部类别或关闭。进入**高级**可逐项调整通知、侧链过滤、阈值和免打扰时段。所有有效更改自动保存。
5. 在 **动态** 按侧链、事件类型及日期筛选数据并导出 CSV 或 JSON，也可切换到图表看事件趋势。**分析**支持 24 小时、7、30、90 天及自定义区间，图表可比较实际与预期的份额数、XMR 收入，也可开启估算算力折线。在两个页面的**图表选项**中可以开关指标，并合并或分开显示同单位的数据。主屏幕可添加四种 Widget，显示当前地址最近一次同步的数据。

应用分别查询三个侧链，付款合计按 coinbase 交易 ID 和交易内部输出索引去重。当部分侧链不可用或缓存过期时，概览会明确标注部分或缓存总额，并保留各侧链最后成功更新时间。历史付款初始加载 90 天，每次同步会按侧链高度继续回填份额。可验证的重组保留在历史中并从链上付款汇总扣除。

### GitHub Actions 产物

推送 `main` 会触发 **Build IPA**。它只归档和打包 Release 构建，在运行页的 Artifacts 下载 `XMRObserver-unsigned-IPA`。ZIP 内的 `XMRObserver-unsigned.ipa` 面向 arm64 真机，安装前需要使用与 App 和 Widget 匹配的 Apple 签名。

独立的 **Tests** 工作流在 Pull Request 时运行，也可在 Actions 页面手动启动。它会上传 XCTest 结果。

### 真机、签名和 Widget

- 在 `ios/project.yml` 将 App 和 Widget bundle ID 改成您团队拥有的 ID。Widget ID 必须以 App ID 加点开头。修改 `APP_GROUP`，重新执行 `xcodegen generate`。
- 在 Apple Developer 配置 App ID、Widget ID 及 App Group。两个 Target 关联同一个 App Group。在 Xcode 的 Signing & Capabilities 为两个 Target 选择同一团队，按需启用自动签名。
- 使用真机验证 App Group、BGTask 和本地通知授权。App Store / TestFlight 分发需要具备相应权限的 Apple Developer Program 团队。CI 同时提供面向真机的未签名 Release IPA 和单独的模拟器测试结果。

### 数据和通知

应用直接查询 Observer 和 XMRvsBeast 的公开 API，使用 SwiftData 按地址存储付款、份额、池快照和事件。每个钱包可独立设置通知种类、侧链、最低付款金额、声音与静音时段。后台刷新优先轮询较久未刷新的已关注钱包。首次同步建立基线，iOS 的 `BGAppRefreshTask` 由系统择机调度。后台刷新间隔和通知到达时间均无保证。

## 测试

Linux 或 macOS 可运行 `scripts/test.sh` 检查 Swift 6 核心。GitHub Actions 构建 App 和 Widget，并运行 iOS 模拟器测试。

## 实现边界

- 抽奖页展示已核实的公共轮次和未注册状态，将可用的历史和日志整理为记录卡片。实际记录字段以服务端返回为准。服务器端资格、钱包中奖归属、失败抽签和奖励算力持续时间缺少已验证的成功响应契约，对应告警尚不可用。
- 付款金额是观察到的公开链上输出。成熟度按 Observer 链尖和共识解锁高度估算。应用无法读取钱包余额。
- 份额和付款的历史完整度受 Observer 索引范围、分页回填、重组查询范围及本地快照覆盖限制。统计报告将近似值、样本不足和缺失单独标注。详情见 [分析模型](docs/analysis.md)。
- 真机签名、系统后台调度和本地通知送达需在设备上验证。
