# 参与 AgentRing

[中文](CONTRIBUTING.zh.md) · [English](CONTRIBUTING.md)

感谢参与 AgentRing。运行时现在是自包含 macOS App + DSH 插件 + 固件；改动尽量
聚焦，让 App、core 和固件容易审查和测试。

## 仓库结构

| 路径 | 内容 |
|---|---|
| `macos/AgentRingCore/` | Swift 6 状态机、配置、帧渲染、配对辅助与测试 |
| `macos/Sources/AgentRing/` | SwiftUI App + 内嵌 HTTP/TCP 服务 |
| `macos/AppStore/` | App Store 截图与元数据 |
| `packages/dsh-plugin/` | DeepSeek Harness 宿主插件 |
| `firmware/esp32/agentring_ring/` | ESP32-C3 Arduino sketch |
| `hardware/` | 照片与可打印的 V5 外壳 |
| `scripts/` | hook shim、Codex/Claude/WorkBuddy hook 安装器、版本/构建/安装脚本与配对端到端测试 |
| `docs/` | 安装、使用、配对、架构、配置、硬件、开发、决策 |
| `tools/` | 本地小工具（ASCII 灯环预览、PNG 渲染） |

## 需求

- macOS 14+ 用于 App 和服务。
- Xcode 27 / Swift 6 与 Xcode 命令行工具。
- Python 3 + Pillow（`python3 -m pip install pillow`）用于 App 图标。
- Arduino IDE 2.x + **esp32 by Espressif 3.x**（固件）。
- Node.js 22+ 只用于开发脚本（DSH 插件测试、hook 安装器、`install:app`、
  `version:*`、`build:firmware`、`tools/ring-ascii.mjs`）；AgentRing 运行时无 Node
  依赖。
- DeepSeek Harness CLI（`dsh`）只在开发 DSH 插件时需要。

## 初始化

```sh
git clone <repo-url> AgentRing
cd AgentRing
swift test --package-path macos/AgentRingCore
npm test                        # DSH 插件
./macos/build.sh                # 构建 dist/AgentRing.app
```

App 启动即启动内嵌服务；没有独立 daemon 需要安装。`npm run install:app` 是直发构建
可选的 LaunchAgent，正常开发不需要。

## 代码风格

- **Swift**：四空格缩进；非显然的公开行为写 `///`；长文件用 `// MARK:`。保持原生：
  不引入 web view 或第三方 UI 依赖。
- **JavaScript**：ES modules、两空格，保持文件既有风格；DSH 插件无依赖。
- **固件**：两空格，注释解释硬件行为而不是复述代码；除官方 esp32 core 外不引依赖。
- **Markdown**：合理换行；相对链接。
- 不要提交 Wi-Fi 凭据、API key、token 或签名材料；Wi-Fi 运行时配网并写入 NVS。

## 测试

- Core：`swift test --package-path macos/AgentRingCore`（状态机、配置、渲染、几何、
  配对核心）。每个状态/配置/渲染修复都加回归测试。
- 插件：`npm test`；版本一致：`npm run version:check`。
- App：`swift build -c release --package-path macos`、`./macos/build.sh`，手动过一遍
  **预览 / 灯光 / 来源 / 通用**。
- 固件：
  `arduino-cli compile --fqbn "esp32:esp32:esp32c3:CDCOnBoot=cdc,PartitionScheme=min_spiffs" firmware/esp32/agentring_ring`；
  有硬件时烧录并看串口。CI 用 ESP32 core 3.3.12。
- 服务冒烟：启动 App 后
  `curl -s http://127.0.0.1:7801/health` 和
  `curl -s http://127.0.0.1:7801/state`。

## DSH 插件改动

```sh
dsh plugin --profile desktop add "$PWD/packages/dsh-plugin"
```

Host 插件在进程内加载。改 `index.js` 后重启 DSH，或在 Plugins 里关开 bundle。
用 `curl -s http://127.0.0.1:7801/state` 验证。

## Hook 安装器改动

Codex、Claude Code 和 WorkBuddy 共用 `scripts/agentring-hook.sh`；安装器把它复制到
`~/.agentring/hook.sh`，只合并自己的 hook 条目（`~/.codex/hooks.json`、
`~/.claude/settings.json`、`~/.workbuddy/settings.json` + `~/.codebuddy/settings.json`）。
先用 `--dry-run` 测试，再确认工具下一次会话出现在灯环上。内嵌服务**不**在 App 内运行
安装器；不要给沙盒服务加这些工具配置的写入路径。

## App 与 core 改动

- 纯逻辑放 `macos/AgentRingCore/`；App target 只负责 HTTP、UI 和持久化。
- 新增配置字段时，更新 `RingConfig` 默认值/范围、Swift 测试、必要时
  `/capabilities`，以及两份 `docs/configuration`。
- 新增动效/调色板时，更新 `RingConfig`（允许集合与默认值）、`FrameRenderer`、Swift
  测试，以及 `AgentRingModel.swift` 里 `/capabilities` 返回的 `Capabilities.fallback`。
- 开 PR 前跑 `swift test` 和 Xcode 无签名构建：

```sh
xcodebuild -project macos/AgentRing.xcodeproj -scheme AgentRing \
  -configuration Debug CODE_SIGNING_ALLOWED=NO build
```

## 提交

用祈使句主题，例如 `fix(core): keep error state until the next turn` 或
`feat(service): add TCP frame stream`；正文解释*为什么*。无关重构分开提交。

## 发布

1. 设 `VERSION`，把 CHANGELOG 的 `[Unreleased]` 改成日期版本，更新
   `SECURITY.md`，然后 `npm run version:sync`。
2. `npm test`、`swift test --package-path macos/AgentRingCore`、
   `npm run version:check`。
3. `swift build -c release --package-path macos && ./macos/build.sh`；安装并确认
   App 与 service 版本。
4. 编译固件；烧录后确认 `/health` 的 `streamFrames ≈ 30/s`。
5. 更新截图并打 tag。
