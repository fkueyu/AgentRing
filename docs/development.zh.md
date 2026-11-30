# 开发

[中文](development.zh.md) · [English](development.md)

## 前置

- macOS 14+ 与 Xcode 27 / Swift 6。
- Xcode 命令行工具（`swift`、`swiftc`、`iconutil`、`sips`）。
- Python 3 + Pillow，用于 `macos/make-icon.py`。
- Arduino IDE 2.x + esp32 core 3.x（固件）。
- Node.js 22+ 只用于 DSH 插件测试和可选的 Codex / Claude hook 安装器；
  AgentRing 运行时没有 Node 依赖。
- DeepSeek Harness CLI（插件开发，`dsh`）。

## 初始化

```sh
git clone <repo-url> AgentRing
cd AgentRing
swift test --package-path macos/AgentRingCore
./macos/build.sh
open dist/AgentRing.app
```

App 是 `macos/` 下的 Swift Package；`macos/AgentRingCore/` 是 SPM 与 Xcode 工程
共用的本地 Swift package。

## 本地化

App 提供简中/英文。静态文案在
`macos/Resources/{en,zh-Hans}.lproj/Localizable.strings`，以中文源字符串为 key；
`build.sh` 会把两个 `.lproj` 复制进 bundle。运行时拼接的字符串（计数、状态、
动效标签）走 `Sources/AgentRing/Localization.swift` 的 `L10n`。新增文案时两份
`.strings` 都要改，并用 `AGENTRING_LANGUAGE=en` 跑一次检查英文布局。

## 测试

```sh
npm test                                        # DSH 插件
swift test --package-path macos/AgentRingCore   # 42 个测试
```

Swift 测试覆盖每会话状态机（完成停留、静默降级、session-end 宽限、乱序保护、
持久化）、v3 配置默认值/范围/回退，以及 72 字节帧渲染（布局、语义/来源颜色、
待机、功耗预算、夜间模式）。修 `AgentRingCore` 的 bug 前先加回归测试。

构建 App：

```sh
swift build -c release --package-path macos
./macos/build.sh
xcodebuild -project macos/AgentRing.xcodeproj -scheme AgentRing \
  -configuration Debug CODE_SIGNING_ALLOWED=NO build
```

`build.sh` 编译 SPM 可执行文件、打包 `Info.plist`、生成图标并 ad-hoc 签名
`dist/AgentRing.app`。

## Core 开发

`macos/AgentRingCore/Sources/AgentRingCore/`：

- `RingStateStore.swift` — 事件词汇、状态机、TTL、持久化。
- `RingConfig.swift` — v3 schema、默认值、范围、回退。
- `FrameRenderer.swift` — 纯渲染：布局、配色、动效、gamma、功耗、待机、夜间。
- `RingModels.swift` — 事件、snapshot、wire/持久化类型、hook mapper。

内嵌服务与 App 在 `macos/Sources/AgentRing/`：

- `EmbeddedService.swift` — HTTP 7801、TCP 7802、预览、持久化、来源。
- `HTTPServer.swift` — loopback HTTP/1.1 服务。
- `FrameStreamServer.swift` — TCP 帧流与 Bonjour 广播。
- `AgentRingApp.swift` — 菜单栏场景、设置窗口、AppDelegate。
- `AgentRingModel.swift` — `/state`（1.5 s）、`/health`（3 s）、配置防抖。
- `RingLayerView.swift` — `/frame` 驱动的 24 个 CALayer。
- `SettingsView.swift`、`PreviewTab.swift`、`LightingTab.swift`、
  `SourcesTab.swift`、`GeneralTab.swift` — 四页界面。

截图可用 `AGENTRING_TAB=preview`（或 `lights`、`sources`、`options`）、
`AGENTRING_LANGUAGE=en`、必要时 `AGENTRING_WINDOW_HEIGHT=1150`。
`AGENTRING_BASE=http://127.0.0.1:7803` 让 UI 指向实验服务。

App 是菜单栏工具（`LSUIElement`），没有 Dock 图标。图标被隐藏时，在 macOS
「菜单栏」设置和 Thaw / Bartender / Ice 里允许 AgentRing。

## DSH 插件开发

```sh
dsh plugin --profile desktop add "$PWD/packages/dsh-plugin"
```

profile 里存的是指向当前 checkout 的 symlink。改 `index.js` 后重启 DSH，或在
Plugins 里关开 bundle。插件只连 `127.0.0.1:7801`，不需要凭据。

## 固件开发

接线和烧录见 [硬件](hardware.zh.md)。提交前编译：

```sh
arduino-cli compile --fqbn "esp32:esp32:esp32c3:CDCOnBoot=cdc,PartitionScheme=min_spiffs" \
  firmware/esp32/agentring_ring
```

不要提交 `.bin`。串口命令或 NVS key 变了要同步 `docs/hardware.zh.md` 和
`CHANGELOG.md`。

## 配对协议与端到端测试

配对契约见[灯环配对协议](pairing.zh.md)；改协议先改文档，再改固件和 App 两端。

- 纯解析/存储逻辑：`macos/AgentRingCore/Sources/AgentRingCore/` 下的
  `StreamHello.swift`、`PairingLine.swift`、`PairingStore.swift`。
- 单元测试：`macos/AgentRingCore/Tests/AgentRingCoreTests/PairingCoreTests.swift`。
- 端到端（不需要硬件）：`scripts/pairing_e2e.py` 起一个假灯环，验证
  “闭窗拒绝 → 开窗敲门 → 候选配对 → 收帧 → 重连 → revoke → legacy 收帧”。

```sh
swift test --package-path macos/AgentRingCore
swift build --package-path macos
python3 scripts/pairing_e2e.py          # 默认端口 1801/1802
AGENTRING_E2E_HTTP_PORT=1811 AGENTRING_E2E_STREAM_PORT=1812 python3 scripts/pairing_e2e.py
```

`--keep-data` 保留临时数据目录，`--verbose` 打印详细日志。

## 风格与提交

- JavaScript 两空格、Swift 四空格、C++ 两空格。
- 纯逻辑放 `AgentRingCore/`，便于脱离 HTTP/定时器测试。
- commit 用 `fix(area): …` / `feat(area): …`，正文解释*为什么*。
- CI 跑 DSH 插件测试、Swift core 测试、Swift/Xcode 构建和 ESP32 固件编译；
  开 PR 前本地跑一遍。
- 不要提交 Wi-Fi 凭据、token 或签名材料。

## 文档

- `README.md`（中文）和 `README.en.md`（英文）是对外入口：官网、App 下载、支持的硬件和
  使用方法；两边保持同步。构建和贡献细节放在本目录，不要堆回 README。
- `docs/installation.md` / `.zh.md` 负责部署、升级、卸载和安装排障；
  `docs/usage.md` / `.zh.md` 负责界面和日常行为。
- 每篇说明文档都有中英两版；同一次改动里一起更新。`CHANGELOG.md` 保持英文。
- 配置字段、路由或渲染规则变化时，`docs/configuration.md` / `.zh.md` 和对应
  ADR 要一起改。
- 截图在 `docs/images/`；先重新构建 App，确保侧边栏版本是最新的。

## 发布清单

1. 设 `VERSION`，把 `CHANGELOG.md` 的 `[Unreleased]` 改成日期版本，更新
   `SECURITY.md` 的版本表，然后 `npm run version:sync`。
2. `npm test`、`swift test --package-path macos/AgentRingCore`、
   `npm run version:check`。
3. `swift build -c release --package-path macos && ./macos/build.sh`，安装 App，
   确认侧边栏/关于页显示新 App 与 service 版本（`/health.version`）。
4. 编译固件，烧录后确认 `/health` 的 `streamFrames ≈ 30/s`。
5. 更新截图和所有提到版本/UI 的文档。
6. 只打 tag 记录源码；固件通过官网刷写器的 manifest 发布（见
   `scripts/build-firmware.mjs`）。不要在 GitHub Release 里附加 App 构建产物：App 走
   Mac App Store，仓库只放源代码和文档。
