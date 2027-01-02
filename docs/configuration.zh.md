# 配置与 HTTP API

[中文](configuration.zh.md) · [English](configuration.md)

内嵌服务拥有全部显示行为。如果 `~/.agentring/` 已存在就使用它，否则使用
`~/Library/Application Support/AgentRing/`：

| 路径 | 作用 |
|---|---|
| `config.json` | v3 显示/布局/动效/来源配置 |
| `state.json` | 上次会话快照，服务重启后恢复 |
| `rings.json` | 已配对灯环、密钥和吊销列表 |
| `identity.json` | 这台 Mac 的 `hostId`（UUID v4） |
| `hook.sh` / `hook.log` | Codex/Claude/WorkBuddy 共享 hook shim 与简短日志 |

## 配置分组

`POST /config`（以及 `PATCH /config`）接受一个 v3 对象。缺失字段会回退到**默认值**，
而不是当前值，所以调用方必须发送完整对象——macOS App 就是这么做的。服务清洗结果、
原子写入，并把清洗后的配置作为响应返回。每个字段都按普通值处理，没有“主题”会
静默改写其他字段。

### 显示

| Key | 范围 / 值 | 默认 | 说明 |
|---|---|---|---|
| `accent` | `state`、`source`、`neon`、`sunset`、`mint`、`aurora`、`ember`、`rainbow` | `state` | 运行中会话的配色 |
| `rainbowSpeed` | 0–2 | 0.35 | 彩虹色相移动速度 |
| `brightness` | 0.05–1.0 | 0.5 | gamma 后的全局亮度 |
| `standby` | `dot`、`orbit`、`breathe` | `dot` | 无会话时的待机动效 |
| `standbyPalette` | `mono`、`neon`、`sunset`、`mint`、`aurora`、`ember`、`rainbow` | `mono` | 待机颜色；只有 mono 用 `standbyColor` |
| `standbySpeed` | 0.2–3.0 | 1.0 | 待机动效速度，独立于会话动效 |
| `standbyColor` | `#rrggbb` | `#b4beff` | mono 待机颜色 |
| `gamma` | 0.8–2.6 | 1.0 | >1 加深暗部、硬化过渡 |
| `currentLimitMa` | 300–2000 | 900 | 估算电流超限时整帧缩放 |
| `nightMode.enabled` | boolean | false | |
| `nightMode.startMinute` / `endMinute` | 0–1439 | 23:00–07:00 | 一天中的分钟 |
| `nightMode.brightness` | 0.02–0.5 | 0.08 | 夜间窗口内的亮度上限；App 滑杆范围是 0.02–0.40 |

### 布局

| Key | 范围 / 值 | 默认 | 说明 |
|---|---|---|---|
| `mode` | `split`、`focus`、`rotate` | `split` | |
| `maxAgents` | 1–8 | 4 | 超出的会话不显示 |
| `gapLeds` | 0–3 | 1 | 分段之间的暗灯数 |
| `showIdle` | boolean | false | 空闲会话是否占一段 |
| `rotateSeconds` | 3–60 | 8 | 仅 rotate 使用 |

### 动效

| Key | 范围 / 值 | 默认 |
|---|---|---|
| `speeds.<state>` | 0.2–3.0 | 1.0 |
| `effects.thinking` | `breathe`、`comet` | `breathe` |
| `effects.tool` | `breathe`、`comet`、`pulse` | `comet` |
| `effects.editing` | `patches`、`pulse` | `patches` |
| `effects.waiting` | `breathe`、`blink` | `breathe` |
| `effects.done` | `flash`、`solid` | `flash` |
| `effects.error` | `blink`、`solid` | `blink` |
| `doneHoldSeconds` | 2–30 | 8 |
| `staleMinutes` | 2–60 | 10 |

`comet` 显示为巡游，`patches` 显示为雨滴；`flash` 和 `blink` 都是闪烁；`solid`
（常亮）只保留给完成/报错。不在该状态允许范围内的动效会回退到该状态的默认值。

### 调色板

| Id | 名称 | 类型 | 用于 | 说明 |
|---|---|---|---|---|
| `state` | 状态色 | identity | accent | `stateColors` |
| `source` | 来源色 | identity | accent | `sources` 里的工具颜色 |
| `mono` | 单色 | mono | standby | 用 `standbyColor` |
| `neon` | 霓虹 | ramp | 两者 | `#00e5ff → #7c4dff → #ff2d95` |
| `sunset` | 日落 | ramp | 两者 | `#ff3d6e → #ff7a45 → #ffd166` |
| `mint` | 薄荷 | ramp | 两者 | `#2ec4b6 → #4cc9f0 → #a8e6cf` |
| `aurora` | 极光 | ramp | 两者 | `#2dd4bf → #38bdf8 → #818cf8 → #a855f7` |
| `ember` | 暖光 | ramp | 两者 | `#ffe2a8 → #ffb56b → #ff7a59 → #ff5e7a` |
| `rainbow` | 彩虹 | hue | 两者 | 色相环，速度见 `rainbowSpeed` |

等待、完成、报错始终使用 `stateColors`，即使运行中选择的是 ramp 或彩虹。

### 来源与状态色

`sources` 把 source id 映射到 `{enabled, color}`；`stateColors` 把六个状态
（`thinking`、`tool`、`editing`、`waiting`、`done`、`error`）映射到 hex。
未知来源用 `#8c8ca0`，未知状态颜色回退到内置默认值。

### 迁移

当前配置版本是 3。内嵌服务读取已有的 v3 `config.json`，没有 v1/v2 迁移代码：缺失
字段回退默认值，未知键会在下次写入时被丢弃。唯一仍被识别的旧值是
`standby: "rainbow"`，清洗时会变成 `standby: "orbit"` 加
`standbyPalette: "rainbow"`。移动旧配置前先备份 `~/.agentring/config.json`。

## 来源检测

`GET /sources` 回答两个问题：工具是否安装、AgentRing 是否已接入。只读文件，
不安装、不修改。

| 工具 | 安装条件 | 接入条件 |
|---|---|---|
| `dsh` | `~/.dsh` 存在 | `~/.dsh/profiles/<name>/package.json` 或 `node_modules/@local/agentring-dsh` 存在 |
| `codex` | `~/.codex` 存在 | `~/.codex/hooks.json` 含 `agentring` |
| `claude` | `~/.claude` 存在 | `~/.claude/settings.json` 含 `agentring` |
| `workbuddy` | `~/.codebuddy` 存在 | `~/.codebuddy/settings.json` 含 `agentring`；安装器同时写入桌面端的 `~/.workbuddy/settings.json`，但探测不读这个文件 |

`bridge.state` 为 `installed` 或 `missing`（页面也能显示 `disabled`、`mismatch`、
`manual`，但当前探测不会产出这些值）。内嵌探测返回 `installable: false` 且没有
`command`；hook 安装使用仓库命令（`npm run install:codex` / `npm run install:claude` /
`npm run install:workbuddy`），`POST /sources/<id>/install` 在当前构建返回 `501`。
页面仍显示检测结果、来源开关和颜色。以后新增 agent 需要在
`macos/Sources/AgentRing/EmbeddedService.swift` 加一个探测，并在 `SourcesTab.knownIDs`
和 `RingConfig` 的默认 `sources` 里登记。

## 动效预览

`POST /preview {state, effect, ttlMs}` 在服务里放一个临时覆盖：`/frame` 和物理灯环
显示 App 正在试听的合成帧。默认 TTL 45 秒（限制 1 秒–10 分钟），App 预览打开时每
15 秒续期，关闭/切段/窗口消失时 `DELETE /preview`。覆盖过期后自动回到实时会话。
`GET /preview` 只返回一次性帧，不改变灯环。

## HTTP API

| Method | Path | 说明 |
|---|---|---|
| GET | `/state` | 会话、活跃数、时间戳；`?config=1` 带配置 |
| GET | `/config` | 完整 v3 配置 |
| GET | `/capabilities` | 动效/调色板 ID、标签、色板、默认值（`version: 2`） |
| GET | `/sources` | 每个 agent 的安装/接入状态；仅 loopback |
| POST | `/sources/<id>/install` | 当前构建返回 501；hook 从仓库安装 |
| POST, PATCH | `/config` | 完整 v3 对象；清洗、持久化并回显 |
| POST | `/config/reset` | 恢复服务默认值 |
| POST | `/ingest` | 统一事件：`{source, event, session_id, cwd, tool, kind, message}` |
| POST | `/ingest?source=codex` | 原始 Codex/Claude/WorkBuddy hook 负载；服务负责映射 |
| POST | `/forget` | 删除一个会话（`{sessionId}`）或全部（`{all:true}`） |
| POST | `/demo` | `{enabled:true}` 切换为 3 个合成会话，供演示/审核；`{enabled:false}` 恢复实时状态 |
| GET | `/frame` | 最新帧：`颗数 × 3` 字节 RGB（`content-length: 颗数*3`，24 颗灯珠时 72 字节） |
| GET | `/preview?state=&effect=` | 一次性 `颗数 × 3` 字节合成帧；状态/动效未知返回 400；仅 loopback |
| POST | `/preview` | 把 `{state, effect, ttlMs}` 镜像到灯环直到 TTL 过期，返回 `{ok, state, effect, expiresAt}`；仅 loopback |
| DELETE | `/preview` | 撤销预览，恢复实时帧（204）；仅 loopback |
| OPTIONS | 任意 | 预检，返回 204 |
| GET | `/rings` | `{rings, hostId}`；rings 含已配对和 legacy 条目 |
| GET | `/pairing` | `{open, until, candidates[]}` |
| POST | `/pairing/open` | `{seconds}` 打开配对窗口（30–600 秒，默认 120）；返回配对数据 |
| POST | `/pairing/close` | 关闭窗口，拒绝未完成的候选 |
| POST | `/pairing/accept` | `{id,name}` 配对选中候选；等灯环确认后写入 `rings.json`；失败返回 400/503 |
| POST | `/rings/unpair` | `{id}` 忘记灯环：在线先调灯环 `/unpair`，离线记 `revoked`；返回 `{ok, removed, ringReachable}` |
| POST | `/rings/rename` | `{id,name}` 重命名；返回 `{ok, ring:{id,name,pixels,shape}}` |
| POST | `/rings/identify` | `{id}` 让灯环闪 5 次；灯环不在线返回 400 |
| GET | `/health` | 存活、service 版本、会话数、帧/流计数、`hostId`/`hostName`/`pairing`/`rings[]`、当前 preview |
| TCP | `:7802` | 原始帧流：每帧 `颗数 × 3` 字节，约 30 fps，长连接 |
| HTTP | 灯环 `:8080` | `GET /version`、`GET /pair`、`GET /geometry`、需 token 的 `POST /geometry`、`POST /ota`、`POST /identify`、`POST /unpair`（`X-AgentRing-Token`）；仅 Wi-Fi/局域网 |

`/capabilities` 返回 `{version: 2, standby, accents, standbyPalettes, effects}`。
`accents` / `standbyPalettes` 是 option 列表，`kind` 为 `state`、`source`、`mono`、
`ramp` 或 `hue`。

`/health` 还包含 `ok`、`version`、`sessions`、`demo`、`port`、`pixels`、`shape`、
`preview`、`frames`、`lanFrames`、`lanLastFrameAt`、`lanLastFrameFrom`、
`lastFrameAt`、`lastFrameFrom`、`hostId`、`hostName`、`pairing:{open, until,
candidates[]}`、`rings[]`（元素含 `id,name,pixels,shape,connected,ip,lastFrameAt,
lastSeen,legacy`），以及 `streamClients`、`streamFrames`、`streamLastFrameAt`、
`streamLastFrameFrom`。`lan*` 计数恒为 `0` / `""`（为兼容保留）；实际生效的是 stream
计数。App 用 stream 计数判断灯环在线，用 `rings[]` 判断每个环的归属与在线。

HTTP 绑定 `127.0.0.1:7801`（仅 loopback）；TCP 帧流绑定 `0.0.0.0:7802`，供局域网
灯环连接。没有鉴权或 TLS，见 [SECURITY.md](../SECURITY.md)。

## 持久化与安全

- 配对身份在 `identity.json`（`hostId`），已配对灯环在 `rings.json`
  （id/name/secret/pixels/shape/lastIp/pairedAt/lastSeen），离线忘记的 id 在
  `revoked` 里保留 7 天；都原子写入。格式见 [配对协议](pairing.zh.md#3-持久化)。
- 配置在 `POST /config` 和 reset 时原子写入。
- 会话在事件后 400 ms 序列化到 `state.json`；心跳不会每个 tick 都写盘。重启后恢复。
- 服务在 App 进程内，没有 daemon 日志或需要守护的独立进程。（`npm run install:app`
  可以为直发构建注册可选的 LaunchAgent；App Store 版不使用。）
- 所有 `7801` 路由（包括 `/state`、`/config`、`/sources`、`/frame`、`/health`、preview
  和配对接口）都仅限 loopback；`7802` 的 TCP 流只读且局域网可见。

## 调校说明

呼吸最低约 3–4% 满量程；巡游用柔和亚 LED 头。这些是针对 8-bit WS2812 而非屏幕预览
调的。环形渐变的每颗灯用 `(j + 0.5) / size`，单灯分段也落在 stop 中间而不是边缘。
