<p align="center"><img src="macos/Resources/Logo.png" width="112" alt="AgentRing logo"></p>

# AgentRing

[中文](README.md) · [English](README.en.md) · [官网](https://ainx.ink/agentring/)

把本机 AI agent 的实时状态变成一圈 24 颗 WS2812B 灯珠的视觉信号。

AgentRing 是一个本地优先的 macOS App，状态机、渲染器和本地服务都内置于 App。
它收集 Codex / DeepSeek Harness / Claude Code 的活动，渲染 72 字节 RGB 帧，
同时提供给 App 预览和 ESP32-C3 灯环。运行时不再需要外部 Node daemon，也不再使用
launchd 守护进程。

当前版本 **0.9.0** · [官网](https://ainx.ink/agentring/) · [安装](docs/installation.zh.md) · [使用](docs/usage.zh.md) · [更新日志](CHANGELOG.md)

![预览](docs/images/settings-preview.png)

截图是中文界面；在 **通用 → 语言** 中可切换英文。

## 功能

- **一眼看到状态**：等待审批、报错、改文件、执行工具、等模型回复、完成和空闲各有颜色和动效；待机与运行共用一套调色板（单色 / 霓虹 / 日落 / 薄荷 / 极光 / 暖光 / 彩虹），等待、完成、报错始终保留提醒色。
- **一帧到底**：`macos/AgentRingCore/` 里的 Swift `FrameRenderer` 是唯一渲染器；App 预览读 `/frame`，ESP32 读 7802 的持久 TCP 帧流，两边字节完全一致。
- **自包含服务**：HTTP API（`127.0.0.1:7801`）、TCP 帧流（`0.0.0.0:7802`）、配置/状态持久化和 Bonjour 广播都由 App 进程内提供，不再需要 Node 或 launchd。
- **原生 macOS App**：SwiftUI 菜单栏工具，设置窗口四页——预览、灯光、来源、通用；会话列表在预览页下半部分。
- **双语**：**通用 → 语言** 可切换中文/英文，默认跟随系统。
- **演示模式**：**通用 → 维护** 可用 3 个合成会话替换真实会话，没有 agent 或硬件也能演示预览、菜单栏和灯环动效。
- **固件更新**：**通用 → 灯环固件** 读取官网 manifest、下载 app 镜像并校验 SHA-256。App Store 版通过 Wi-Fi OTA 写入 `min_spiffs` 备用分区；直发版/恢复工具还可走 ESP32-C3 原生 USB。两者都保留 Wi-Fi/NVS。
- **预览同步灯环**：在 **灯光 → 状态** 试听动效时，灯环收到同一帧；退出预览立即恢复实时状态。
- **来源页检测接入**：检测 DeepSeek Harness / Codex / Claude Code，以及 DSH 插件、Codex / Claude hooks 是否已安装。hook 安装目前通过仓库命令（`npm run install:codex` / `install:claude`）；其他工具仍可直接上报 `/ingest`。
- **DSH 宿主插件**：生命周期、工具调用、审批和 `ask_user_question` 都会上报。
- **无线配网**：没有 Wi-Fi 时板子启动 `AgentRing-XXXX` 热点；手机打开 `192.168.4.1` 配网，凭据写入 NVS。
- **可复现**：Swift 6 状态/配置/渲染测试、插件测试、SPM/Xcode 构建和 Arduino CLI 固件构建。

## 结构

```text
AgentRing/
├── macos/
│   ├── AgentRingCore/      Swift 6 状态机、配置、帧渲染 + 测试
│   ├── Sources/AgentRing/  SwiftUI App + 内嵌 HTTP/TCP 服务
│   └── build.sh
├── packages/dsh-plugin/    DeepSeek Harness 宿主插件
├── firmware/esp32/         ESP32-C3 + 24×WS2812B
├── hardware/               3D 打印外壳与实拍照片
├── scripts/                hook shim 与可选的 Codex / Claude hook 安装器
├── docs/                   安装、使用、架构、配置、硬件、开发、决策
└── tools/                  终端预览、PNG 渲染
```

```text
DSH ──插件─────────┐
                   ├─→ AgentRing.app (127.0.0.1:7801) ─→ TCP 7802 (72B @30fps) ─→ ESP32-C3 ─→ 24×WS2812B
Codex ──hooks──────┘          │
                              └─→ App 内预览 / frame
```

## 快速开始

### 需求

macOS 14+、Xcode 27 / Swift 6、Xcode 命令行工具；App 图标需要 Python 3 + Pillow
（`python3 -m pip install pillow`）；刷固件需要 Arduino IDE 2.x + esp32 core 3.x。
硬件清单见 [硬件](docs/hardware.zh.md)。

运行 AgentRing 不需要 Node.js 22+；Node 只用于 DSH 插件测试和可选的 Codex / Claude
hook 安装器。

### 1. 构建并安装 App

```sh
git clone <repo-url> AgentRing
cd AgentRing
swift test --package-path macos/AgentRingCore
./macos/build.sh
cp -R dist/AgentRing.app /Applications/
open /Applications/AgentRing.app
```

App 启动时会自动启动内嵌服务，并广播 `_agentring._tcp`。菜单栏出现图标，无 Dock 图标。
如果图标被 Thaw / Bartender / Ice 或 macOS「系统设置 → 菜单栏」隐藏，先允许 AgentRing 显示。

### 2. 验证本地服务与灯环

```sh
curl -s http://127.0.0.1:7801/health | python3 -m json.tool
# sessions、frames、streamClients、streamFrames
```

灯环通过 Bonjour 找到 Mac 并连接 TCP `7802`；正常时 `streamClients: 1`，
`streamFrames` 持续增长。App 的 **通用** 页显示同样状态。

### 3. 安装 DSH 插件

```sh
dsh plugin --profile desktop add "$PWD/packages/dsh-plugin"
```

改插件代码后重启 DSH，或在 Plugins 里关掉再打开。来源页会检测 DSH 和插件是否已安装。

### 4. 接入 Codex / Claude Code

在仓库里安装 hooks：

```sh
npm run install:codex     # 只装 Codex
npm run install:claude    # 只装 Claude Code
```

安装器会合并到 `~/.codex/hooks.json` / `~/.claude/settings.json`，保留已有 hooks，
修改前备份，可重复执行。来源页会检测安装结果；App 内一键安装仍在 App Store 待办里。

### 5. 编译并烧录固件

```sh
CLI="/Applications/Arduino IDE.app/Contents/Resources/app/lib/backend/resources/arduino-cli"
FQBN="esp32:esp32:esp32c3:CDCOnBoot=cdc,PartitionScheme=min_spiffs"
"$CLI" compile --fqbn "$FQBN" firmware/esp32/agentring_ring
"$CLI" upload  -p /dev/cu.usbmodemXXXX --fqbn "$FQBN" firmware/esp32/agentring_ring
```

首次开机启动 `AgentRing-XXXX` 热点；手机连接后打开 `http://192.168.4.1/` 配网，
或在 115200 串口输入 `wifi`。灯环通过 `_agentring._tcp` 找同一子网的 Mac；
必要时在 `config.h` 设置静态 `AGENTRING_HOST`。

### 6. 验收

- 来源页至少一个「已接入」；
- 预览页出现运行中的会话；
- 在 灯光 → 状态 点一个动效，灯环显示同一帧；
- `curl /health` 的 `streamClients` 为 1，`streamFrames` 持续增长。

完整安装、升级、卸载和排障见 [安装](docs/installation.zh.md)；界面和日常使用见
[使用](docs/usage.zh.md)。

## 文档

| 文档 | 内容 |
|---|---|
| [安装](docs/installation.zh.md) | 需求、App/内嵌服务/固件、接入 agent、升级卸载、排障 |
| [使用](docs/usage.zh.md) | 四个页面、状态与调色板、预览、来源、快捷键、FAQ |
| [架构](docs/architecture.zh.md) | 数据流、状态机、渲染、插件、App 与内嵌服务 |
| [配置与 API](docs/configuration.zh.md) | 配置项、调色板/动效、来源检测、HTTP 端点 |
| [硬件](docs/hardware.zh.md) | 接线、供电、配网、烧录、排障 |
| [开发](docs/development.zh.md) | 目录约定、测试、构建、插件热重载、发布清单 |

## 状态与限制

- 当前版本 0.9.0；配置 v3。本开发线已移除外部 Node daemon，服务由 App 自己提供。
- 目前主要接入 DeepSeek Harness；Codex / Claude Code hooks 可从仓库安装，但默认不装。Claude Code 的 `StopFailure` 也会驱动报错状态。
- 本地服务没有鉴权：HTTP 只绑 loopback，7802 的只读 TCP 帧流对局域网开放。只在可信网络使用。
- App 内一键安装 hook、App Store 分发路径（USB 刷写、沙盒文件访问、TestFlight）仍在开发中。
- 固件配网热点默认无密码；可在 `config.h` 设置 `AP_PASSWORD`。
- App 目前是 ad-hoc 签名；对外分发需要 Developer ID + notarization。
- 灯环的亮度和颜色以物理 LED 为准；App 预览额外加了光晕和透明度修饰。

## 开发

```sh
npm test                                        # DSH 插件测试
swift test --package-path macos/AgentRingCore   # 42 个 core 测试
swift build -c release --package-path macos
./macos/build.sh
npm run version:check                           # VERSION 与 package.json 一致
```

提交前读 [CONTRIBUTING.md](CONTRIBUTING.md)。安全问题见 [SECURITY.md](SECURITY.md)，
社区规范见 [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md)。

## License

MIT，见 [LICENSE](LICENSE)。
