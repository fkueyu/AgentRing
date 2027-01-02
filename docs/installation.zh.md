# 安装与部署

[中文](installation.zh.md) · [English](installation.md)

AgentRing 由三部分组成：macOS App（内含本地服务）、agent 接入、ESP32-C3 灯环。
没有独立的 Node daemon。仓库还提供可选的 LaunchAgent 安装器（`npm run install:app`），
只用于直发构建；App Store 版和普通启动都不需要它。

| 组件 | 运行位置 | 作用 |
|---|---|---|
| AgentRing.app | Mac | 菜单栏 UI、内嵌 HTTP/TCP 服务、渲染器、设置与预览 |
| Agent 接入 | Mac | 把 agent 活动上报到 `127.0.0.1:7801` |
| ESP32-C3 灯环 | 局域网 | 物理灯珠显示（默认 24 颗） |

日常使用见 [使用说明](usage.zh.md)；配置和 HTTP 参考见 [配置](configuration.zh.md)。

## 需求

- macOS 14 或更高。
- Xcode 27 / Swift 6 与 Xcode 命令行工具。
- Python 3 + Pillow 用于 App 图标（`python3 -m pip install pillow`）。
- 固件：Arduino IDE 2.x + **esp32 by Espressif 3.x**，或同版本 `arduino-cli`。
- 硬件：ESP32-C3、24 × WS2812B 灯环（默认；也支持 1–300 颗的灯环或灯条）、5 V 电源，
  接线见 [硬件](hardware.zh.md)。

运行 AgentRing 不需要 Node.js 22+；Node 只用于开发脚本：Codex / Claude / WorkBuddy
hook 安装器、`install:app`、`version:sync` / `version:check`、`build:firmware`、
`tools/ring-ascii.mjs` 和 DSH 插件测试。

```sh
git clone <repo-url> AgentRing
cd AgentRing
swift test --package-path macos/AgentRingCore
```

## 1. 构建并运行 App

```sh
./macos/build.sh
cp -R dist/AgentRing.app /Applications/
open /Applications/AgentRing.app
```

App 是菜单栏工具（`LSUIElement`），没有 Dock 图标。启动时会自动启动内嵌服务：

- HTTP API：`127.0.0.1:7801`（仅 loopback）
- 原始帧流：`0.0.0.0:7802`（局域网，灯环连接到这里）
- Bonjour 广播 `_agentring._tcp`，灯环据此找到 Mac
- 配置/状态/配对持久化和帧渲染（每颗灯珠 3 字节）

如果菜单栏图标被隐藏，在 macOS「系统设置 → 菜单栏」和 Thaw / Bartender / Ice
里允许 AgentRing 显示。设置窗口用 `⌘,` 或菜单栏打开。

本地构建是 ad-hoc 签名；分发给其他 Mac 需要 Developer ID 签名和 notarization。

验证服务：

```sh
curl -s http://127.0.0.1:7801/health | python3 -m json.tool
# ok: true、version、sessions、frames、streamClients、streamFrames、rings
```

App 侧边栏应显示 **服务已连接**；**通用** 页显示同样的服务和灯环状态。

### 配置与状态

内嵌服务优先使用已存在的 `~/.agentring/`（历史路径），否则使用
`~/Library/Application Support/AgentRing/`：

| 路径 | 作用 |
|---|---|
| `config.json` | 显示/布局/动效/来源配置（v3） |
| `state.json` | 上次会话，重启后恢复 |
| `rings.json` | 已配对灯环、密钥和吊销列表 |
| `identity.json` | 这台 Mac 的 `host_id`（UUID v4） |
| `hook.sh` / `hook.log` | Codex/Claude/WorkBuddy 安装器写入的共享 hook shim 及其日志 |

直接从仓库运行 shim 时，日志写在 `scripts/` 下脚本旁边。

不再有 `daemon.log`。服务日志用 **Console.app** 或从终端启动 App 查看。

HTTP 只接受 loopback；7802 的原始 TCP 流对局域网开放。没有鉴权或 TLS，
只在可信网络使用。见 [SECURITY.md](../SECURITY.md)。

## 2. 接入 agent

![来源页](images/settings-sources.png)

打开 **来源** 页，会检测工具是否安装、AgentRing bridge 是否存在。hook 安装目前
通过仓库命令完成；App 沙盒内不执行安装器。

### DeepSeek Harness

DSH 插件是仓库里的本地 bundle：

```sh
dsh plugin --profile desktop add "$PWD/packages/dsh-plugin"
```

重启 DSH，或在 **Plugins** 里关掉再打开。来源页应显示 DeepSeek Harness 已接入。
验证事件：

```sh
curl -s http://127.0.0.1:7801/state
```

使用 DSH 桌面版实际运行的 profile（通常是 `desktop`）。

### Codex

```sh
npm run install:codex       # node scripts/install-codex-hooks.mjs
npm run uninstall:codex
```

安装器把共享 shim 复制到 `~/.agentring/hook.sh`，把 7 个 AgentRing hook 事件合并到
`~/.codex/hooks.json`，修改前备份，保留其他 hooks。Codex 下次运行可能要求确认
hook 信任；批准即可。hook 只对本地执行的任务生效，云端任务不会触发本地 hook。

### Claude Code

```sh
npm run install:claude      # node scripts/install-claude-hooks.mjs
npm run uninstall:claude
```

安装器合并到 `~/.claude/settings.json`，保留已有 hooks（包括 CodeIsland 等），
写时间戳备份，可重复执行。Claude Code 可能要求确认一次新 hooks。

Claude Code 通过 `StopFailure` 上报失败轮次，因此红色报错状态也适用于 Claude。

### WorkBuddy

```sh
npm run install:workbuddy  # node scripts/install-workbuddy-hooks.mjs
npm run uninstall:workbuddy
```

安装器把共享 shim 复制到 `~/.agentring/hook.sh`，把 7 个 WorkBuddy hook 事件
（`SessionStart`、`UserPromptSubmit`、`PreToolUse`、`PostToolUse`、`Notification`、
`Stop`、`SessionEnd`）合并到 `~/.workbuddy/settings.json`（WorkBuddy 桌面端）和
`~/.codebuddy/settings.json`（CodeBuddy IDE），修改前备份，保留其他 hooks。
WorkBuddy 使用与 Claude Code 兼容的 hook 负载，因此活动会以橙色 `WorkBuddy` 来源显示在
灯环与来源页；可能需要在首次运行时确认信任新 hooks。

### 其他 agent

任何能运行本地命令的工具都可以上报：

```sh
curl -sS -X POST 'http://127.0.0.1:7801/ingest?source=myagent' \
  -H 'content-type: application/json' \
  -d '{"event":"thinking","session_id":"demo","cwd":"/tmp/demo","tool":"bash"}'
```

`event` 可以是 `session-start`、`turn-start`、`thinking`、`tool-start`、`tool-end`、
`waiting`、`turn-end`、`error`、`session-end` 或 `control`（心跳）。`tool-start` 可带
`kind`（`edit` / `write` / `apply_patch` 等）标记为 `editing`；不带时服务按 `tool`
名称分类。`source` 使用配置 `sources` 里已有的键可获得颜色和来源页开关；未知来源使用
默认颜色。事件只允许 loopback，适配器必须和 App 在同一台 Mac。见
[配置](configuration.zh.md#配置分组)。

## 3. 构建并配网灯环

裸板最快的方式是[网页刷写器](https://ainx.ink/agentring/flash/)：用 Chrome 或 Edge
打开，USB-C 连上控制器，安装已发布的固件。只有需要改固件本身时，才走下面的源码编译。

按 [硬件](hardware.zh.md) 接线：灯环 DIN 到 **GPIO10**、共地、灯环 5 V，
必要时加 330 Ω 和电平转换。

编译和烧录（Arduino IDE 2.x 或其 CLI）：

```sh
CLI="/Applications/Arduino IDE.app/Contents/Resources/app/lib/backend/resources/arduino-cli"
FQBN="esp32:esp32:esp32c3:CDCOnBoot=cdc,PartitionScheme=min_spiffs"

"$CLI" compile --fqbn "$FQBN" firmware/esp32/agentring_ring
"$CLI" upload  -p /dev/cu.usbmodemXXXX --fqbn "$FQBN" firmware/esp32/agentring_ring
```

首次开机启动配网 AP `AgentRing-<ring_id>`（8 位 hex，channel 6）， captive portal 在
`http://192.168.4.1/`。选择 2.4 GHz 网络，确认灯的形态与灯珠数（默认 24 颗灯环），
保存后 portal 关闭。App 会从连接问候里读取这两个值，预览与实体始终一致。串口 115200 备用：

```text
wifi            串口配网
wifi portal     重新打开配网 AP
wifi status     显示 SSID / IP / RSSI / MAC
wifi clear      清除 Wi-Fi
pair            查看配对状态
pair clear      清除配对并重启
geometry        查看灯珠数与形态
geometry 60 strip   设置 1–300 颗、灯环或灯条（写入 NVS）
info            LED 引脚/数量/形态、帧间隔、Wi-Fi 状态、portal 地址
reboot
```

灯环通过 mDNS（`_agentring._tcp`）发现服务，并选择同子网 IPv4。发现不稳定时设置
静态地址：

```c
// firmware/esp32/agentring_ring/config.h
#define AGENTRING_HOST "192.168.1.20"
```

灯环和 Mac 必须在同一子网，Mac 防火墙允许灯环访问 TCP `7802` 和 mDNS。验证：

```sh
curl -s http://127.0.0.1:7801/health | python3 -m json.tool
# streamClients: 1, streamFrames 约 30/s 增长, streamLastFrameFrom = 灯环 IP
```

**通用 → 灯环** 里灯环那一行显示 IP 和实时帧率；只有尚未配对任何灯环时，卡片才退化为
**连接** 行。

### 配对灯环

固件 0.10.0 起，灯环与 Mac 首次使用需要显式配对一次；0.10.0 之前的固件不发配对
hello，仍能免配接收帧。

1. 先升级 Mac 上的 App，再让灯环在线，通过 **通用 → 灯环 → 检查并更新固件…**（或
   **固件更新** 区的 **检查更新**、**更新固件**）升级；升级前旧灯环会以旧条目的形式
   继续收帧。
2. **通用 → 灯环 → 配对灯环…** 打开 2 分钟窗口；灯环进入蓝色呼吸并出现在候选列表后
   选中 **配对**，灯环白闪 3 次即成功。
3. 多台 Mac / 多个灯环各自配对，互不串台。灯环换主人时在 App 里 **忘记此灯环…**，
   或 10 秒内连续断电重插 3 次。

前提：Mac 与灯环在同一广播域、允许 mDNS 组播、AP 未开 client isolation（企业/访客
Wi-Fi 常见，一开就发现不到）。协议与排错见[灯环配对协议](pairing.zh.md)。

## 4. 验收

- [ ] `curl /health` 返回 `ok: true`、版本和持续增长的 `streamFrames`。
- [ ] 侧边栏显示 **服务已连接** 和 **灯环已连接**。
- [ ] **通用 → 灯环** 列出已配对灯环；配对后灯环白闪 3 次并开始收帧。
- [ ] **来源** 页对你使用的 agent 至少有一个「已接入」。
- [ ] **预览** 页列出会话，灯环显示对应颜色/动效。
- [ ] **灯光 → 状态** 预览同时作用于屏幕和物理灯环。
- [ ] 菜单栏图标显示活跃数和提醒图标。

## 5. 升级

```sh
git pull
swift test --package-path macos/AgentRingCore
./macos/build.sh
# 先退出 AgentRing
cp -R dist/AgentRing.app /Applications/
open /Applications/AgentRing.app
```

没有 daemon 需要重启；退出再打开 App 即重启内嵌服务。hooks 和 DSH 插件独立于
App 构建；更新插件后重启 DSH。跨小版本升级前如自定义颜色，先备份
`~/.agentring/config.json`。

## 6. 卸载

```sh
node scripts/install-claude-hooks.mjs --uninstall     # 如果装过
node scripts/install-codex-hooks.mjs --uninstall      # 如果装过
node scripts/install-workbuddy-hooks.mjs --uninstall  # 如果装过
node scripts/install-app.mjs --uninstall              # 如果装过 launchd 自启动
rm -rf /Applications/AgentRing.app
rm -rf ~/.agentring                                   # 配置、状态、灯环配对、身份、hook shim
```

先退出 App。只有使用了 `~/Library/Application Support/AgentRing/` 时才需要删它。
hook 安装器只会移除自己在 `~/.codex/hooks.json`、`~/.claude/settings.json`、
`~/.workbuddy/settings.json` 和 `~/.codebuddy/settings.json` 里的条目；这一步交给
`--uninstall`，其他 hooks 才能保留下来。

## 排障

- **App 显示服务离线**：可能有进程占用 7801/7802。用
  `lsof -nP -iTCP:7801 -sTCP:LISTEN` 和 `lsof -nP -iTCP:7802 -sTCP:LISTEN`
  检查；退出旧 App（或另一个 AgentRing 实例）。菜单里的 **重启服务** 或 **通用** 页的
  重启链接可以就地重启内嵌服务。
- **灯环在线但没有会话**：用上面的 curl 测试 `/ingest`，再检查来源适配器。
- **灯环发现不了**：确认 `dns-sd -B _agentring._tcp local.` 能看到 `AgentRing`；
  允许 App 的本地网络权限；或设置 `AGENTRING_HOST`。
- **hooks 不触发**：看 `~/.agentring/hook.log`；Codex 可能需要 hook 信任。
- **日志**：从终端启动 App 查看 `NSLog`，或用 Console.app 过滤 `AgentRing`。
