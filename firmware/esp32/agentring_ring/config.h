#pragma once

// ---- 网络 ----
// Wi-Fi 通过串口配置并保存在 NVS，不需要改这里。
// 如果想让固件自带一份兜底配置（例如没有 NVS 的板子），可以填下面两项；
// 留空时首次启动会提示用串口执行 `wifi` 配网。
#define WIFI_SSID ""
#define WIFI_PASS ""
#define WIFI_CONNECT_TIMEOUT_MS 15000

// 配网热点：没连上 Wi-Fi 时自动开启。SSID 带灯环 id，例如 AgentRing-65123456
// （`AgentRing-` + 8 位 hex，19 字符，远低于 802.11 的 32 字符上限）。
// AP_PASSWORD 留空 = 开放热点（配网页只在配网期间存在）。
#define AP_SSID_PREFIX "AgentRing"
#define AP_PASSWORD ""

// Mac 的地址。留空则用 mDNS 自动发现局域网里的 AgentRing service
// （服务类型 _agentring._tcp）。发现失败时才回退到这里的静态 IP。
#define AGENTRING_HOST ""
// Service TCP frame stream (72-byte RGB frames over one connection).
#define AGENTRING_STREAM_PORT 7802

// ---- OTA ----
// LAN-only HTTP OTA endpoint. The token is shared with the macOS app; it is a
// guard against accidental requests, not a substitute for a trusted network.
#define AGENTRING_OTA_PORT 8080
#define AGENTRING_OTA_TOKEN "agentring-ota-2026"
#define AGENTRING_FW_VERSION "0.10.5"

// ---- 配对（docs/pairing.zh.md §4.4/§4.5）----
// 未配对时每 5 s 扫一次同子网候选 Mac，最多敲 8 个。
#define AGENTRING_PAIR_KNOCK_INTERVAL_MS 5000
#define AGENTRING_PAIR_MAX_CANDIDATES 8
// 连候选 Mac 的 TCP 超时（配对流程，比收帧连接更短）。
#define AGENTRING_PAIR_CONNECT_TIMEOUT_MS 1500
// 发完 hello 后等一行回复（ok/wait/reject/revoke/pair）的超时。
#define AGENTRING_HELLO_REPLY_TIMEOUT_MS 2500
// 收到 wait 后保留连接等 pair/reject 的总超时。
#define AGENTRING_PAIR_WAIT_TIMEOUT_MS 200000
// 已配对但拿不到 Mac TXT 时，probe 回退最多 10 s 一次。
#define AGENTRING_PROBE_INTERVAL_MS 10000
// 已配对找不到 pair_host 时的最大重试间隔（§7）；首次重试 1 s，逐步退避到这里。
#define AGENTRING_DISCOVER_RETRY_MS 5000
// Wi-Fi 连续失败多久才认为这张网不可用、切到配网热点。路由器重启/漫游
// 通常几十秒就回来，过早切 portal 会把恢复拖到一分钟以上。
#define AGENTRING_PORTAL_AFTER_MS 120000u
// 已经在配网热点里时，后台重试已保存网络的间隔（有人连着热点时不重试）。
#define AGENTRING_PORTAL_STA_RETRY_MS 15000u

// ---- 断电重置（§8）----
// 10 s 内连续上电 3 次 → 清配对；正常 OTA 重启发生在开机 10 s 之后，不计数。
#define BOOT_RESET_WINDOW_MS 10000
#define BOOT_RESET_COUNT 3
// POST /identify 的白闪次数（约 3 s）。
#define AGENTRING_IDENTIFY_FLASHES 5

// ---- 硬件 ----
#define LED_GPIO 10         // 灯环 DIN（实物接 IO10；避开 strapping 2/8/9 和 USB 18/19）
// 默认 24 颗灯环；实际颗数与形态存在 NVS（geometry），由配网门户或串口设置。
#define LED_DEFAULT_COUNT 24
#define LED_MAX_COUNT 300

// 板载单色 LED（IO3）目前不驱动，留给以后做配网/连接状态指示。
// 需要时再打开，并按板子确认极性：
// #define STATUS_LED_GPIO 3
// #define STATUS_LED_ACTIVE_LOW 0

// ---- 行为 ----
#define FRAME_INTERVAL_MS 33   // ~30 fps（圆环扫动更顺滑）
#define STREAM_READ_TIMEOUT_MS 2000
// 连续失败 3 × 2 s 就重连。灯环 1.5 s 收不到帧就开始呼吸琥珀，等满 10 s（5 次）
// 才断开的话，一次 Wi-Fi 静默抖动会被看成十几秒断联；重连本身只要几百毫秒。
#define OFFLINE_AFTER_FAILURES 3
// Link-loss indication: an amber comet for 30 s, then all LEDs off.
#define APP_LINK_FRESH_MS 1500
#define APP_DISCONNECT_LED_MS 30000
// 配对成功后先安静这么久再允许画断联动画：白闪结束时固件才刚掉头去重连，
// 这一段本来就不该被当成“App 掉线”，否则配对刚成功就闪橙色。
#define AGENTRING_PAIR_GRACE_MS 5000
