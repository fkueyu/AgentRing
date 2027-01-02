# App Store 素材

[中文](README.zh.md) · [English](README.md)

这里放 AgentRing 的 Mac App Store 截图和本地化元数据。截图是 2560 × 1600 PNG，
每种语言三页：预览、灯光、通用。截图取自 App，并开启了演示模式；App Store 构建的界面一致。
来源页不在截图里：该页只展示本地检测结果、各来源的开关和颜色，以及 App Store 版接入说明
链接，不会修改任何 agent 的配置文件。

仓库里现有的截图截自 0.9.2，通用页还是配对之前的布局。上传前请用 0.10.5 构建重新截图
（开启演示模式，`AGENTRING_TAB=preview`、`options` 或 `general`）：现在的通用页包含灯环卡
（灯环列表、配对灯环…、固件更新区）、偏好卡和版本页脚。

完整可复制版本（含分类、年龄分级、隐私、出口合规和审核联系人）在
[`listing/zh-Hans/listing.md`](listing/zh-Hans/listing.md)。下面的文本文件是同一份
文案按 App Store Connect 字段拆分的结果。

元数据文件按 App Store Connect 字段命名：

- `name.txt`、`subtitle.txt`、`promotional_text.txt`
- `description.txt`、`keywords.txt`
- `support_url.txt`、`marketing_url.txt`、`privacy_url.txt`
- `release_notes.txt`、`review_notes.txt`

App 版本：**0.10.5**。

上传前：

1. 登录 App Store Connect，在团队 `UKK3BUGG85` 下创建
   `ink.ainx.AgentRing` 的 macOS App 记录。
2. 分类选 **开发者工具**（次要：工具），年龄 4+。
3. 每种语言上传三张截图。
4. 粘贴对应元数据。
5. 在 Xcode 选择 AgentRing scheme、**Any Mac**，然后 **Product → Archive**。
6. 在 Organizer 选择 **Distribute App → App Store Connect → Upload**。
   Xcode 会直接上传，不需要手动 `.pkg`；前提是 App Store Connect 已有
   相同 Bundle ID 的 App 记录。
7. 提交时附上审核备注，尤其演示模式步骤。

App Store target 带 App Sandbox、Hardened Runtime、网络 client/server，没有 USB
entitlement。所有构建的固件更新都走 OTA；空白板与救砖用
<https://ainx.ink/agentring/flash/>。直发构建（`./macos/build.sh`）功能一致。

`com.apple.security.network.server` 是刻意保留的：App 在 TCP 7802 监听，因为灯环
会主动连上来（Bonjour `_agentring._tcp`）；7801 则只绑定 127.0.0.1，供自带界面和 CLI
hooks 使用。0.9.0 提交时 App Review 把它判成“声明了但没用到”，回复内容与验证步骤见
[`app-review-entitlement-reply.md`](app-review-entitlement-reply.md)，同样的说明也是
`metadata/*/review_notes.txt` 的第一段。不要为了消除警告删掉这个 entitlement——删了灯环
和 hooks 都会失效。
