# App Store 素材

这里放 AgentRing 的 Mac App Store 截图和本地化元数据。截图是 2560 × 1600 PNG，
每种语言四页：预览、灯光、来源、通用。截图取自 App Store 构建（没有 USB 控件），
并开启了演示模式。

元数据文件按 App Store Connect 字段命名：

- `name.txt`、`subtitle.txt`、`promotional_text.txt`
- `description.txt`、`keywords.txt`
- `support_url.txt`、`marketing_url.txt`、`privacy_url.txt`
- `release_notes.txt`、`review_notes.txt`

上传前：

1. 登录 App Store Connect，在团队 `UKK3BUGG85` 下创建
   `com.agentring.app` 的 macOS App 记录。
2. 分类选 **开发者工具**（次要：工具），年龄 4+。
3. 每种语言上传三张截图。
4. 粘贴对应元数据。
5. 构建分发归档：
   `xcodebuild -project macos/AgentRing.xcodeproj -scheme AgentRing -configuration Release -archivePath /tmp/AgentRing.xcarchive archive`
   再用 App Store 分发证书导出/上传。
6. 提交时附上审核备注，尤其演示模式步骤。

App Store target 带 App Sandbox、Hardened Runtime、网络 client/server，没有 USB
entitlement。固件更新走 OTA。直发构建（`./macos/build.sh`）保留 USB 刷写用于恢复。
