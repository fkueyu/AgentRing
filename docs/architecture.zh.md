# 架构

[中文](architecture.zh.md) · [English](architecture.md)

AgentRing 只做一件事：把本机 agent 活动变成清晰、克制的灯光信号。状态机、渲染器和
本地 API 都在 macOS App 内，从 agent 事件到灯珠的路径短且只有一个负责方。

## 组件

| 组件 | 路径 | 职责 |
|---|---|---|
| Core | `macos/AgentRingCore/` | 状态机、v3 配置、按几何渲染的帧渲染器、固件清单/版本、配对辅助、测试 |
| 内嵌服务 | `macos/Sources/AgentRing/EmbeddedService.swift` | HTTP 7801、TCP 7802、持久化、配对存储、Bonjour、预览 |
| macOS App | `macos/Sources/AgentRing/` | 菜单栏 UI、预览、会话列表、显示设置、灯环状态 |
| DSH 插件 | `packages/dsh-plugin/` | 把 DeepSeek Harness 事件转换为 `/ingest` 事件 |
| Hook shim | `scripts/agentring-hook.sh` | 把 Codex / Claude / WorkBuddy hook 负载转发到 `/ingest` |
| 固件 | `firmware/esp32/agentring_ring/` | Wi-Fi 配网、mDNS、hello/配对、TCP 帧流、WS2812 输出 |

没有外部 daemon，也没有 `daemon/` 目录。仓库提供可选的 LaunchAgent 安装器
（`scripts/install-app.mjs`，`npm run install:app`），只用于直发构建；App Store 版和
普通启动都不需要。

## 数据流

```text
DSH 插件 ── HTTP POST /ingest ──┐
Codex/Claude/WorkBuddy hooks ───┤
                                ▼
                    AgentRing.app (Swift)
                    RingStateStore → FrameRenderer
                          │              │
                          │              ├─→ App 内预览 /frame
                          │              └─→ TCP 7802 (颗数×3 B @30fps) → ESP32-C3
                          └─→ /state、/config、/sources、/health
```

App 是唯一渲染器。预览和固件读同一份 `FrameRenderer.render` 字节（App 走 HTTP
`/frame`，灯环走 TCP 流），所以 UI 改动不会在算法层与物理灯环漂移。预览额外加
光晕/透明度修饰；灯带收到原始 8-bit RGB。

## 状态模型

`macos/AgentRingCore/Sources/AgentRingCore/RingStateStore.swift` 接受一套事件词汇：

```text
session-start | turn-start | thinking | tool-start | tool-end
waiting | turn-end | error | session-end | control
```

记录按 `source:sessionId`（回退 cwd）索引，包含 `source`、`sessionId`、`cwd`、
`label`、`tool`、`state`、`since`、`updated`、`ended`。`tool-start` 带 `kind` 或工具名；
写入/编辑类工具（`apply_patch`、`edit`、`write`、`patch`、`create_file`、
`str_replace`、`multi_edit`、`insert`）映射为 `editing`，其余为 `tool`。
`snapshot()` 应用时间转换和乱序保护：

- `done` 在 `doneHoldSeconds`（默认 8 秒）后变 `idle`；
- `done` 之后 45 秒内到达的 `tool-start` / `tool-end` 不会把会话拉回运行状态；
  `error` 之后的 `turn-end` 被忽略；
- 工作状态（`thinking` / `tool` / `editing`）超过 `staleMinutes`（默认 10 分钟）
  没有事件就降为 `idle`；`waiting` 豁免，因为审批可能等很久；
- `session-end` 保留 3 分钟宽限，避免桌面 agent 每轮关闭 hook session 时灯环闪烁；
- `idle` 记录 45 分钟没有更新会被删除；
- 心跳（`control`）只刷新 `updated`，不会创建或复活会话。

灯环优先级：`waiting > error > editing > tool > thinking > done > idle`。

## 渲染

`macos/AgentRingCore/Sources/AgentRingCore/FrameRenderer.swift` 是纯函数：
snapshot + config + `now` + 灯珠几何进，`颗数 × 3` 字节 RGB 出。

- **布局**：`split` 按会话分环，`focus` 只显示最紧急的一个，`rotate` 轮流显示。
- **动效**：`pulse`、`breathe`、`solid`、`comet`（巡游）、`blink`、`flash`、
  `patches`（雨滴）。巡游用亚 LED 高斯头和 smoothstep 尾巴，光点不是逐格跳。
- **颜色**：一条 accent 调色板决定运行外观——identity（`state`、`source`）、
  环形渐变（neon/sunset/mint/aurora/ember）或彩虹色相。等待/完成/报错始终使用
  语义提醒色。
- **功耗**：估算电流超过 `currentLimitMa` 时整帧等比缩放。
- **待机**：动效（`dot`、`orbit`、`breathe`）和颜色（`mono` + 共享渐变 + 彩虹）
  是两个独立轴。旧的 `rainbow` 待机模式迁移为 `orbit` + rainbow 调色板。
- **夜间模式**：本地时间窗口内压低亮度。
- **动效预览**：`GET /preview?state=&effect=` 走同一渲染管线；`POST /preview`
  安装带 TTL 的临时覆盖，`/frame` 和 7802 流都读它；`DELETE /preview` 恢复实时。

所有输出都是 8-bit RGB；固件转 GRB 后交给 ESP32 RMT。

## 内嵌服务

`EmbeddedService.swift` 是 Swift actor，持有：

- `RingStateStore`、`RingConfig`，以及 `~/.agentring/` 或
  `~/Library/Application Support/AgentRing/` 的持久化。
- 一个极简 loopback HTTP/1.1 服务（`HTTPServer.swift`，7801）。每个连接一个请求，
  客户端是 App、hooks 和本地适配器。
- 一个 TCP 帧服务（`FrameStreamServer.swift`，7802），通过 Bonjour 广播
  `_agentring._tcp`（TXT 带 `host_id`），只向已配对客户端按各自几何推帧；未配对灯环在
  配对窗口内登记为候选。
- 固件更新（`FirmwareUpdater.swift`）：manifest 获取、SHA-256 校验，再用 token 保护的
  Wi-Fi OTA 写入灯环的 `min_spiffs` 备用槽。所有构建共用这一条路径；空白板与救砖用
  官网网页刷写器（ESP Web Tools，整片 merged 镜像）。
- `/ingest`、`/state`、`/config`、`/capabilities`、`/sources`、`/preview`、
  `/frame`、`/health`、`/forget`、`/demo`、`/rings`、`/pairing`、
  `/pairing/open|close|accept`、`/rings/unpair|rename|identify`，以及返回 501 的
  `*/install` 占位。

HTTP 服务显式绑定 `127.0.0.1`，对任何非 loopback 请求返回 403。
服务在 `AppDelegate.applicationDidFinishLaunching` 启动；没有独立进程需要安装、
重启或监管。App 的“重启服务”按钮只是停再启进程内服务。

安全：HTTP 只绑 loopback；TCP 帧流对局域网开放，供灯环连接，并按配对 secret 校验已配对
客户端（旧固件 v1 兼容路径不校验）。没有 TLS，只防误配/串台，不防主动攻击，只在可信
网络使用。服务不保存 agent 内容，只保留预览页需要的短会话元数据。

## 灯环配对与多环

每个灯环从 `ESP.getEfuseMac()` 生成稳定的 8 位 `ring_id`，Mac 首次启动生成并持久化
`host_id`（UUID）。Mac 在 `_agentring._tcp` 的 TXT 里带 `id/name/v=2`，灯环的 TXT
带 `id/px/sh/fw/st`；TXT 只用于地址发现，不承担信任。

- **配对**：未配对灯环在同网段主动“敲门”（hello v2 `state=unpaired`）。普通 Mac 回
  `reject`；App 开着配对窗口的 Mac 回 `wait` 并在「通用 → 灯环」列出候选。用户选中后
  Mac 下发 `pair host/secret`，灯环存 NVS、白闪 3 次并重连；Mac 落库 `rings.json`。
- **日常连接**：灯环只连 TXT `id` 等于自己 `pair_host` 的 Mac，hello v2 带 secret，
  Mac 校验通过才回 `ok` 并推帧。`/health` 的 `rings[]` 是多环的唯一数据源。
- **多环与几何**：一台 Mac 可配多个灯环，30 fps 泵按每个客户端 hello 的
  `(pixels, shape)` 渲染并分发；几何以灯环 NVS 为准，编辑走灯环 `POST /geometry`。
- **兼容**：0.10.0 之前的灯环不发 v2 hello，仍能收帧但不被认领；流服务把它上报为
  名称为“旧灯环”的 legacy 条目，带“旧固件”标签，App 引导 OTA。
- **重置**：App 内“忘记”优先在线 `POST /unpair`，离线则记 `revoked` 等灯环下次连接；
  物理重置是 10 秒内连续断电重插 3 次。

协议细节（NVS 键、行格式、状态机、超时、验收矩阵）见
[灯环配对协议](pairing.zh.md)，取舍见 [ADR-011](decisions.zh.md)。

## 来源检测

`EmbeddedService.swift` 里的 `SourceProbe` 只读文件：

- DeepSeek Harness：`~/.dsh` 存在，且 `~/.dsh/profiles/*/package.json` 提到
  `agentring`，或 `node_modules/@local/agentring-dsh` 存在。
- Codex：`~/.codex/hooks.json` 含 AgentRing hook。
- Claude Code：`~/.claude/settings.json` 含 AgentRing hook。
- WorkBuddy：`~/.codebuddy` 存在且 `~/.codebuddy/settings.json` 含 AgentRing hook；
  安装器同时写入桌面端的 `~/.workbuddy/settings.json`，但探测只读 CodeBuddy 那个文件。

只读，不安装、不修改。`GET /sources` 仅 loopback，因为包含本地路径。探测返回
`installable: false` 且没有安装命令；hook 安装目前是仓库命令
（`npm run install:codex` / `install:claude` / `install:workbuddy`），
`POST /sources/<id>/install` 返回 501，等 App Store 沙盒版本把 App 内安装器用 Swift
重做后再启用。

## DSH 插件

插件是 Host 插件，运行在 DSH 进程内，向 `127.0.0.1:7801` 发 fire-and-forget HTTP：

- `agent/created` → `session-start`
- `agent/status` → 运行中 `thinking`，空闲 `turn-end`
- `tools/pre-execute` → `tool-start`（带 `tool: exec.name`）；`tools/post-execute` →
  `thinking`
- `approval/request` → `waiting`（带 `tool: req.toolName`），决定后 `thinking`
- `user-questions/request` → `waiting`（带 `tool: 'question'`），回答后 `thinking`
- `agent/error` → `error`（带 message）
- `agent/disposed` → `session-end`

每 30 秒用 `ctx.agents.list()` 和 `/state` 对账，并为已知会话发心跳。一个 keep-alive
socket 保持事件顺序，避免每次转换都握手。Host 插件没有 HMR：改 `index.js` 后重启
DSH 或关开 bundle。

## macOS App

`macos/Sources/AgentRing/` 是原生 SwiftUI 菜单栏 App：

- `AgentRingApp.swift` — 设置 `Window`、AppDelegate 与状态栏衔接；
  `StatusItemController.swift` 负责原生 `NSStatusItem` 及其菜单。
- `AgentRingModel.swift` — 每 1.5 s 轮询 `/state`、每 3 s 轮询 `/health`（配对窗口
  打开时 1.5 s）、每 10 s 轮询 `/sources`；连接时取 `/capabilities`，配置改动 350 ms
  防抖推送，计算活跃/等待/报错数。
- `EmbeddedService.swift`、`HTTPServer.swift`、`FrameStreamServer.swift` — 上述
  进程内服务。
- `AgentRingSession.swift` — 无缓存/无 cookie 的 ephemeral URLSession。
- `SettingsView.swift` — 四页侧边栏（预览、灯光、来源、通用）。
- `RingLayerView.swift` — 用 `/frame` 和每个上报灯珠一个 CALayer 的预览渲染。
- `Theme.swift` — 状态标签、SF Symbols、状态色与来源标签。
- `MenuBarIcon.swift` — 把构建生成的灯环模板图与活跃数、举手、警告图标合成菜单栏图。

`ringConnected` 来自 `/health` 的流计数，所以“服务在线”和“灯环正在收帧”是两个状态。

## 固件

`firmware/esp32/agentring_ring/` 是 ESP32-C3 Arduino sketch，拆成 `leds`、
`portal_ui`、`ring_client`：

- 从 NVS 读 Wi-Fi；没有凭据时启动 SoftAP + captive portal（`192.168.4.1`）；有凭据但
  连不上时会重试最多 120 秒才回退到 portal。
- 用 mDNS 解析 `_agentring._tcp`，选择**同子网 IPv4**（Mac 可能还有桥接/Tailscale）；
  已配对灯环只接受 TXT `id` 等于自己 `pair_host` 的 Mac，并优先尝试缓存的上次 IP。
- 连接 App 的 TCP 帧流 7802，持续读 `颗数 × 3` 字节；不是每帧一个 HTTP 请求。
- 短读就重连；App 重启或网络掉线不会让灯环卡死。
- RGB → GRB，走 ESP-IDF RMT。
- Wi-Fi 或服务不可用时显示暗色离线图案。

轮询、固件 HTTP 和 OTA 取舍见 [架构决策](decisions.zh.md)。
