# 灯环配对协议

[中文](pairing.zh.md) · [English](pairing.md)

这份文档是固件与 macOS App 之间的配对契约。改协议先改这里，再改两端。

## 1. 问题

同一局域网里可能有多台 Mac、多个灯环。原来两端都靠 Bonjour 服务名 `AgentRing` +
“取第一个同子网地址”，团队里谁先应答谁就认主，换台 Mac 就可能连错。mDNS 只能回答
“谁在广播”，回答不了“这个灯环属于谁”。

**目标：**每个灯环有稳定身份，和一台 Mac 显式配对一次，之后只跟那台 Mac 说话。
**非目标：**对抗主动攻击（沿用 ADR-004 的可信局域网口径）；团队可见性（看同事状态）
不做，属产品决策。前提是同一广播域、允许 mDNS 组播、未开 AP/client isolation。

## 2. 身份

| 对象 | 规则 | 示例 |
|---|---|---|
| `ring_id` | 固件取 MAC 后 4 字节（`ESP.getEfuseMac()` 的 `mac[2..5]`，即 OUI 末字节 + 3 字节序列号），格式化为 8 位小写 hex。Mac 只透传，不自行换算 | `c18e1234` |
| 灯环 mDNS 主机名 | `agentring-<ring_id>.local` | `agentring-65123456.local` |
| 灯环 mDNS 实例名 | `AgentRing-<ring_id>` | `AgentRing-65123456` |
| 灯环配网 AP SSID | `AgentRing-<ring_id>` | `AgentRing-65123456` |
| `host_id` | Mac 首次启动生成的 UUID v4，小写带连字符，持久化 | `9f1c…` |
| `host_name` | 本机名 `Host.current().localizedName`，每次启动重新取，不持久化 | `pengyu 的 MacBook Pro` |

`ring_id` 必须能区分同一批次的灯环。0.10.0 及更早的固件取 MAC 的低 32 位，那只是
OUI 加序列号首字节，两片连号芯片会得到同一个 id；Mac 端 `rings.json` 以 id 为主键，
配第二台时就把第一台覆盖了。新固件改用 MAC 后 4 字节。升级后同一盏灯的 id 会变，
所以 App 收到 `state=paired` 且 id 未知时，先按 secret 找回原记录并把 id 迁过去，
名字和配对时间保留；secret 也对不上时回 `revoke`，让灯清掉失效配对，而不是一直重试。

### mDNS 广告

灯环 `_agentring._tcp` TXT：

| key | 值 |
|---|---|
| `id` | `ring_id` |
| `px` | 当前灯珠数 |
| `sh` | `ring` 或 `strip` |
| `fw` | 固件版本，如 `0.10.0` |
| `st` | `paired` 或 `unpaired` |

Mac `_agentring._tcp` TXT：

| key | 值 |
|---|---|
| `id` | `host_id` |
| `name` | `host_name`（截断到 60 字节 UTF-8，避免超长 TXT） |
| `v` | `2` |

TXT 只做**地址发现**，不做信任判断；信任由 secret 校验决定。

## 3. 持久化

### 灯环 NVS（Preferences 命名空间 `agentring`）

| key | 类型 | 说明 |
|---|---|---|
| `pair_host` | string | 已配对 Mac 的 `host_id`；空 = 未配对 |
| `pair_secret` | string | 32 位小写 hex（16 字节随机数），由 Mac 下发 |
| `boot_count` | uchar | 断电重置计数，见 §8 |

`pair_name` 不存：显示名只存在 Mac 上（`rings.json`）。

### Mac 文件（`~/Library/Application Support/AgentRing/`，旧版若存在 `~/.agentring` 则用旧路径）

`identity.json`：

```json
{ "version": 1, "hostId": "9f1c2b7e-4a3d-4f1e-9a2b-12ab34cd56ef" }
```

`rings.json`：

```json
{
  "version": 1,
  "rings": [
    {
      "id": "65123456",
      "name": "我的灯环",
      "secret": "0123456789abcdef0123456789abcdef",
      "pixels": 24,
      "shape": "ring",
      "lastIp": "192.168.20.229",
      "pairedAt": "2026-11-29T23:30:00Z",
      "lastSeen": "2026-11-29T23:31:02Z"
    }
  ],
  "revoked": [
    { "id": "a1b2c3d4", "until": "2026-12-06T23:30:00Z" }
  ]
}
```

- `rings` 是已授权灯环；`revoked` 是“已在 App 里移除但当时灯环离线”的 id，保留 7 天，
  过期项在下次写入时被清掉。
- `secret` 用系统 CSPRNG（`SystemRandomNumberGenerator`）生成 16 字节，写入用原子替换
  （`Data.write(options: .atomic)`）。

## 4. TCP 帧流握手（7802，`_agentring._tcp`）

帧流保持 ADR-005：连接后先一行 UTF-8 文本 hello（`\n` 结尾），随后是 `pixels*3` 字节
RGB 帧。行长度上限 160 字节。解析按 `key=value` token 扫描，未识别字段忽略。

### 4.1 灯环 → Mac hello

```
AGENTRING hello 2 id=<ring_id> pixels=<n> shape=<ring|strip> fw=<ver> state=paired secret=<32hex>
AGENTRING hello 2 id=<ring_id> pixels=<n> shape=<ring|strip> fw=<ver> state=unpaired
AGENTRING hello 2 id=<ring_id> pixels=<n> shape=<ring|strip> fw=<ver> state=probe
AGENTRING hello 1 pixels=<n> shape=<ring|strip>
```

最后一行是旧固件（v1）的 hello；v1 客户端永远收不到文本回复（见 §6）。

### 4.2 Mac → 灯环

| 行 | 含义 |
|---|---|
| `AGENTRING ok` | 校验通过，下一字节起就是帧 |
| `AGENTRING wait` | 未配对，配对窗口已开，连接保留，等用户选 |
| `AGENTRING reject` | 拒绝，随后关闭连接 |
| `AGENTRING revoke` | Mac 认为这个 id 的配对已失效（`revoked` 列表或 secret 不符），灯环应清掉配对 |
| `AGENTRING pair host=<host_id> secret=<32hex>` | 配对成功，灯环保存后回 `paired` 并重连 |

灯环确认配对时反向发一行 `AGENTRING paired`；Mac 收到后落库 `rings.json`、回 `AGENTRING ok`，
随后关闭连接（灯环保存 NVS 后重走“已配对”流程）。

### 4.3 Mac 判定顺序

对每个 v2 hello：

1. `state=paired`：
   - id 在 `revoked` 里 → `revoke` 后关闭；
   - 按 id 查 `rings`；查不到时按 `secret` 查（rekey），把记录迁到新 id 并保留名字和
     配对时间；
   - 命中且 secret 相等 → 发 `ok`，ready，按 hello 的 `pixels/shape` 发帧；
   - 命中但 secret 不等 → `revoke` 后关闭；
   - 既无记录也无 secret 匹配 → `revoke` 后关闭（不是 `reject`），让灯环清掉失效配对，
     而不是一直重试。
2. `state=unpaired`：配对窗口开 → 登记候选（id/ip/pixels/shape/连接），发 `wait`，
   保留连接；窗口关 → `reject` 后关闭。
3. `state=probe`：`rings` 里有该 id → 发 `ok` 后立即关闭（探针，不发帧）；否则
   `reject` 后关闭。仅用于灯环拿不到 Mac TXT 时的回退。
4. 解析失败但以 `AGENTRING hello 2` 开头或含 `state=` → `reject` 后关闭（绝不当作 legacy）。
5. 其他无法解析的 hello 行，或 1 秒内没收到 hello → 当作 legacy 客户端（有行则按行内
   `pixels`，否则 24 颗灯环）发帧，记入 health 的 `legacy=true` 条目；**不发任何文本**；
   不写入 `rings`。

### 4.4 灯环侧行为

- 已配对：先试缓存目标——连上次 IP，发 `state=probe` hello，收到 `ok` 后再用
  `state=paired` 重连（AP 过滤组播时避开 mDNS，把恢复压到百毫秒级）。失败再
  `MDNS.queryService("agentring","tcp")`，取 TXT `id == pair_host` 的实例连接，发
  `state=paired` hello，读一行回复：`ok` → 进入收帧循环；`revoke`/`revoked` → 清配对；
  `reject` 或无回复 → 按退避重试。只有完全拿不到 TXT 时才回退 probe，10 秒最多一次。
- 未配对：每 5 秒扫描一次同子网候选 Mac（最多 8 个，逐个连，连接超时 1.5 s），发
  `state=unpaired` hello，读一行：
  - `wait` → 保留连接，等 `pair`/`reject` 或 200 s 超时；
  - `pair host=… secret=…` → 存 NVS，回 `AGENTRING paired`，闪 3 下白灯，关闭连接并
    重走“已配对”流程；
  - `reject` → 换下一个候选。
- 发现失败退避：1 s → 2 s → 4 s → 5 s 封顶（`AGENTRING_DISCOVER_RETRY_MS`）。
- 已连接后连续 3 次帧读取失败（`OFFLINE_AFTER_FAILURES`）就断开 socket 并重新发现。
  超过 1.5 s 没有新帧（`APP_LINK_FRESH_MS`）开始画断联彗星；30 s 没有新帧
  （`APP_DISCONNECT_LED_MS`）熄灭灯珠直到帧流恢复。配对成功后灯环有 5 s 宽限
  （`AGENTRING_PAIR_GRACE_MS`）保持熄灭并重连。

### 4.5 时序

| 常量 | 值 |
|---|---|
| Mac 等 hello | 1000 ms（超时按 legacy 处理） |
| Mac 等 `paired` 确认 | 8000 ms |
| Mac 候选保留上限 | 180 s |
| 配对窗口 | 默认 120 s，允许 30–600 s |
| 灯环等 hello 回复 | 2500 ms（`AGENTRING_HELLO_REPLY_TIMEOUT_MS`） |
| 灯环单次连接超时 | 1500 ms |
| 灯环敲门间隔 | 5000 ms |
| 灯环等 `pair`/`reject` | 200 000 ms（`AGENTRING_PAIR_WAIT_TIMEOUT_MS`） |
| 灯环重新发现退避 | 1 s → 2 s → 4 s → 5 s 封顶 |
| 灯环 probe 回退 | 仅在看不到任何 TXT 时，10 秒最多一次 |
| 灯环帧读失败阈值 | 连续 3 次 |
| 断联动画延迟 | 1.5 s 无新帧开始；30 s 后熄灭 |
| 配对后重连宽限 | 5000 ms |

## 5. 多灯环与几何

- 一台 Mac 可以配多个灯环；`/health` 的 `rings[]` 是唯一数据源。
- 每个客户端用自己的 hello `pixels/shape`；Mac 的 30 fps 泵对**每一种 (pixels, shape) 组合**
  渲染一次，再按 (像素数, shape) 分发帧。渲染时 shape 决定布局映射，所以形状不同不能共用同一帧。
- 修改几何走灯环 HTTP `POST /geometry`（灯环是几何的唯一真相），灯环重连后 hello 带着
  新几何。Mac 上的 `rings[].pixels/shape` 只是最近一次 hello 的快照。

## 6. 兼容旧固件

- 0.10.0 之前的旧固件不发 v2 hello，仍能连上并收帧（单环用户升级 App 后不掉线）；
  Mac 不发文本、不登记为已配对，`/health` 里出现名为“旧灯环”的 `legacy=true` 条目。
- App 给该条目加“旧固件”标签并引导 OTA；升级后必须走一次配对。
- `AGENTRING_OTA_TOKEN` 仍是 OTA、识别、解绑和几何共用的全局常量
  （`agentring-ota-2026`）；P2 再收紧为 per-ring token。

## 7. 失败与边界

| 情况 | 行为 |
|---|---|
| 灯环找不到 `pair_host` 的 TXT | 1→2→4→5 s 退避重试；看不到任何 TXT 时回退 probe（10 秒最多一次）；1.5 s 没有新帧开始断联彗星，30 s 后熄灭 |
| Mac 上已删除该灯环且灯环离线 | Mac 记 `revoked`（7 天），灯环下次连上收到 `revoke` → 清配对进入未配对 |
| secret 不匹配（rings.json 被拷贝/恢复） | Mac 回 `revoke`；灯环清配对，需重新配对 |
| 多台 Mac 备份恢复成同一 `host_id` | 灯环连先应答的那台；文档提示用“忘记+重新配对”纠正 |
| 灯环连续 `reject`（团队里其他 Mac） | 继续扫描，不改变配对状态 |
| Mac 睡眠 | 灯环离线；唤醒后自动重连 |
| 企业网开 AP/client isolation | 全部发现失败；文档给出 `dns-sd -B _agentring._tcp local.` 与 `nc -vz <ip> 8080` 诊断 |
| `revoke` 累计 | 灯环收到一次即清配对（无需累计） |

## 8. 重置与解绑

- **App 内忘记灯环**：Mac 向灯环 `POST /unpair`（token，10 秒超时）。灯环回包后会立刻
  重启，响应经常丢失，所以失败时 Mac 会再轮询 `GET /pair` 确认灯环是否已不持有配对。
  只要确认灯环在线可达（任一方式），就移除记录并返回 `ringReachable: true`；确认离线时
  移除记录并写 `revoked`，灯环下次连上收到 `revoke` 自动清配对。
- **离线重置（换主人/换 Mac）**：10 秒内连续断电重插 3 次。实现：开机时 NVS
  `boot_count` +1；若 ≥3 → 清配对、`boot_count=0`、重启；否则启动 10 s 定时器把
  `boot_count` 清零。正常 OTA 重启在开机 10 s 之后，不计数。
- **串口**：`pair` 查看配对状态；`pair clear` 清除配对并重启。
- 灯环未配对空闲时：蓝色呼吸（`showPairingWait`）；配对成功：白闪 3 次
  （`showPairingDone`）。

## 9. 灯环 HTTP（8080，`X-AgentRing-Token: agentring-ota-2026`）

| 方法与路径 | 说明 |
|---|---|
| `GET /pair` | `{"id":"65123456","host":"<pair_host>","paired":true,"fw":"0.10.5"}` |
| `POST /identify` | 闪灯 5 次（约 3 s），回 `{"ok":true}` |
| `POST /unpair` | 清配对、回 `{"ok":true}`，1 s 后重启 |

现有 `GET /version`、`GET /geometry`、`POST /geometry`、`POST /ota` 行为不变。
`POST /geometry`、`POST /ota`、`POST /identify`、`POST /unpair` 都需要
`X-AgentRing-Token`；`GET /version`、`GET /pair`、`GET /geometry` 是只读接口，在局域网
上不需要 token。

## 10. macOS loopback HTTP（7801，仅 loopback）

| 方法与路径 | 说明 |
|---|---|
| `GET /health` | 增加 `hostId`、`hostName`、`pairing:{open,until,candidates[]}`、`rings[]`；保留旧字段 |
| `GET /rings` | `{"rings":[…],"hostId":"<host_id>"}` |
| `GET /pairing` | `{"open":bool,"until":…,"candidates":[…]}` |
| `POST /pairing/open` | body `{"seconds":120}`，开窗口（限制 30–600，默认 120），返回完整配对数据 |
| `POST /pairing/close` | 关窗口，所有候选 `reject` 并关闭 |
| `POST /pairing/accept` | body `{"id","name"}`，下发 `pair`，等 `paired` 后落库，回 `{"ok":true,"ring":{…}}`；失败回 `{"ok":false,"error":…}`（400），服务未启动回 503 |
| `POST /rings/unpair` | body `{"id"}`，见 §8；返回 `{"ok":true,"removed":…,"ringReachable":bool}` |
| `POST /rings/rename` | body `{"id","name"}`；返回 `{"ok":true,"ring":{id,name,pixels,shape}}` |
| `POST /rings/identify` | body `{"id"}`；调灯环 `POST /identify` 闪 5 次；返回 `{"ok":true}` 或 400 |

`rings[]` 元素：`{id,name,pixels,shape,connected,ip,lastFrameAt,lastSeen,legacy}`。
`pairing.candidates[]` 元素：`{id,pixels,shape,ip,firmware,connectedAt}`。
`connected` = 当前有 ready 客户端；`ip` 取最近一次连接地址。

## 11. 验收矩阵

| # | 场景 | 期望 |
|---|---|---|
| 1 | 未配对灯环 + App 配对窗口 | 窗口内出现候选；选中后灯环白闪 3 次，`rings[]` 出现记录，帧流开始 |
| 2 | 同一 LAN 两台 Mac、两个灯环 | 各连各的；互换不串台 |
| 3 | 0.10.0 之前的旧固件灯环 | 能收帧；显示为“旧灯环”并带“旧固件”标签；不自动认领 |
| 4 | App 忘记在线灯环 | 灯环清配对、进入未配对；记录移除 |
| 5 | App 忘记离线灯环 | 记录移除；灯环上线收到 `revoke` 后进入未配对 |
| 6 | 10 秒内三连上电 | 已配对灯环清配对，进入未配对 |
| 7 | 拔掉 Mac 网络/睡眠 | 灯环 30 s 内离线动画；恢复后自动重连 |
| 8 | 两个不同像素数灯环 | 各自收到正确长度帧，预览/动效不串 |
| 9 | 识别 | 选中灯环闪 5 次，其他灯环不受影响 |

端到端假环测试：`python3 scripts/pairing_e2e.py`。脚本用标准库起一个假灯环，
走完“闭窗拒绝 → 开窗敲门 → 候选配对 → 收帧 → 重连 → 忘记/revoke → legacy 收帧”全流程。
默认占 1801/1802，可用 `AGENTRING_E2E_HTTP_PORT` / `AGENTRING_E2E_STREAM_PORT` 改端口，
`--keep-data` 保留临时数据目录，`--verbose` 打印详细日志。

## 12. 未决（P2）

- per-ring OTA/geometry token（现在是全局常量，P2 换成配对 secret 派生）。
- `revoked` 到期项在下次写入 `rings.json` 时清理；UI 还不会解释灯环为何被吊销。
- 团队可见性（是否允许同事看到“某灯环在线/在忙”）——产品决策，默认不做。
