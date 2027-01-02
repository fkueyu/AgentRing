# macOS 版 AgentRing

[中文](README.zh.md) · [English](README.md)

原生 SwiftUI 菜单栏 App，内嵌本地服务：不直接读取 agent 内部，预览用的 `/frame`
字节和 ESP32 完全相同。没有外部 daemon；`npm run install:app` 只是直发构建可选的
LaunchAgent 安装器。

```sh
./macos/build.sh
cp -R dist/AgentRing.app /Applications/
open /Applications/AgentRing.app
```

需要 macOS 14+、Xcode 27 / Swift 6，以及图标流水线用的 Python 3 + Pillow。App 和
`AgentRingCore` 都使用 Swift 6 语言模式。App 版本在
构建时取自根目录的 `VERSION` 文件；侧边栏和**通用**页脚分别显示 App 与本地服务
版本。App 用 Swift Package Manager（`Package.swift`）构建，由 `build.sh` 打包并做
ad-hoc 签名。

## Xcode / App Store

Xcode App Store target 以 `project.yml` 为准，生成后的 `AgentRing.xcodeproj` 也提交到仓库，
Xcode 和 CI 不需要安装 XcodeGen。修改 spec 后重新生成：

```sh
cd macos
xcodegen generate
xcodebuild -project AgentRing.xcodeproj -scheme AgentRing \
  -configuration Release CODE_SIGNING_ALLOWED=NO build
```

该 target 已带 App Sandbox + Hardened Runtime、网络 client/server entitlement、
AppIcon asset catalog、隐私清单和两套本地化。`build.sh` 仍用于直接分发构建。App 和
`AgentRingCore` 使用 Swift 6 语言模式；测试命令为
`swift test --package-path macos/AgentRingCore`。

**还不能提交审核：** 签名、TestFlight 和上架提交仍待完成。自包含服务已经内嵌，运行时
不再使用 Node 或 launchd，所有构建的固件更新都走 Wi-Fi OTA；`AppStore/` 里的审核备注与
entitlement 说明已经写好。App 内一键 hook 安装尚未实现：所有构建的来源页都只做探测
（没有安装命令，也没有一键按钮），`POST /sources/<id>/install` 返回 501。

| 文件 | 职责 |
|---|---|
| `Sources/AgentRing/AgentRingApp.swift` | 设置 `Window`、App delegate，并交给状态栏控制器 |
| `Sources/AgentRing/StatusItemController.swift` | 原生 `NSStatusItem`、菜单（设置、提醒行、会话、重启服务、退出）与悬停提示 |
| `Sources/AgentRing/MenuBarIcon.swift` | 把模板灯环与活跃数、提醒图标合成为菜单栏图 |
| `Sources/AgentRing/AgentRingModel.swift` | `/state`（1.5 s）、`/health`（3 s）、`/sources`（10 s）、配置推送 |
| `Sources/AgentRing/SettingsView.swift` | 侧边栏骨架、导航与窗口行为 |
| `Sources/AgentRing/PreviewTab.swift` | 实时灯环预览、图例和集成在其中的会话列表 |
| `Sources/AgentRing/LightingTab.swift` | 灯光工作室骨架：实时预览栏、分区栏和概览卡片 |
| `Sources/AgentRing/LightingPanels.swift` | 显示 / 待机 / 布局 / 状态面板；会话配色 + 每个状态的动效/速度；预览通过 `POST /preview` 镜像 |
| `Sources/AgentRing/SourcesTab.swift` | 每个 agent 的安装/接入状态（通过 `/sources`）、上环开关和色块 |
| `Sources/AgentRing/GeneralTab.swift` | 灯环列表、配对、OTA 固件更新、偏好与版本页脚 |
| `Sources/AgentRing/FirmwareUpdater.swift` | 清单拉取、SHA-256 校验与 Wi-Fi OTA |
| `Sources/AgentRing/RingManagementSheets.swift`、`GeometryEditor.swift`、`ControllerSetupView.swift` | 配对/重命名/忘记弹窗、灯珠几何编辑与接入引导 |
| `AgentRingCore/` | Swift 6 核心：状态机、v3 配置、帧渲染、几何、配对核心、固件辅助，60 个测试 |
| `Sources/AgentRing/EmbeddedService.swift` | 进程内 HTTP 7801/TCP 7802、预览、配对、持久化和来源探测 |
| `Sources/AgentRing/HTTPServer.swift` | loopback HTTP/1.1 服务 |
| `Sources/AgentRing/FrameStreamServer.swift` | TCP 帧流、hello/配对状态机与 `_agentring._tcp` Bonjour 广播 |
| `Sources/AgentRing/SettingsControls.swift` | 会话行、徽标和提醒标签 |
| `Sources/AgentRing/DesignSystem.swift` | 卡片、标题、滑杆、选项块和灯环舞台 |
| `Sources/AgentRing/RingLayerView.swift` | 每个灯珠一个 CALayer，由 `/frame` 以 30 fps 驱动（预览也是本地服务状态） |
| `Sources/AgentRing/AgentRingSession.swift` | 临时 URLSession；不产生 CFNetwork 休眠断言 |
| `Sources/AgentRing/Theme.swift` | 状态标签、SF Symbols、状态色与来源标签 |
| `Sources/AgentRing/Localization.swift` | 语言切换、本地化的本地服务标签和运行时字符串 |
| `Resources/en.lproj`, `Resources/zh-Hans.lproj` | 界面文案；`build.sh` 把两者都复制进 App bundle |
| `Resources/Logo.png` | 用于生成 App 和菜单栏图标的品牌 logo |
| `Resources/MenuBarIcon.png`, `@2x` | 生成后的菜单栏模板图标 |
| `make-icon.py` | 把 logo 裁切/遮罩成 `build.sh` 使用的 1024 px App 图标 |
| `project.yml` | App Store target 的 XcodeGen spec |
| `AgentRing.xcodeproj` | 生成的 Xcode 工程（App Store 打包） |
| `Configuration/` | Info.plist、App Sandbox entitlements 和隐私清单 |
| `Assets.xcassets` | AppIcon asset catalog |

App 是 `LSUIElement`：没有 Dock 图标。如果菜单栏图标没出现，请在 macOS「菜单栏」设置
以及 Thaw/Bartender/Ice 里允许 AgentRing 显示。

界面默认跟随系统语言，可在 **通用 → 偏好** 切换。静态文案在两个 `.lproj` 文件里以中文
源串为 key；运行时文案（计数、本地服务标签、状态）走 `L10n`。新增可见文案需要同时提供
中文 key 和英文值。
