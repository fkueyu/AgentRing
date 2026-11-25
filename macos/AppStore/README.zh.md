# App Store 素材

这里放 AgentRing 的 Mac App Store 截图和本地化元数据。截图是 2560 × 1600 PNG，
每种语言三页：预览、灯光、通用。截图取自 App Store 构建，并开启了演示模式。

完整可复制版本（含分类、年龄分级、隐私、出口合规和审核联系人）在
[`listing/zh-Hans/listing.md`](listing/zh-Hans/listing.md)。下面的文本文件是同一份
文案按 App Store Connect 字段拆分的结果。

元数据文件按 App Store Connect 字段命名：

- `name.txt`、`subtitle.txt`、`promotional_text.txt`
- `description.txt`、`keywords.txt`
- `support_url.txt`、`marketing_url.txt`、`privacy_url.txt`
- `release_notes.txt`、`review_notes.txt`

App 版本：**0.9.0**。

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
entitlement。固件更新走 OTA。直发构建（`./macos/build.sh`）保留 USB 刷写用于恢复。
