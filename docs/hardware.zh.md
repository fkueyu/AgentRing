# 硬件

[中文](hardware.zh.md) · [English](hardware.md)

完整的部署流程（App、内嵌服务、hook、配网和验收）见[部署指南](installation.zh.md)。

## 照片

![24 颗 WS2812B 灯环正面与背面](../hardware/photos/ring-front-back.webp)

24 颗 WS2812B 灯环、ESP32-C3 板与 USB-C 接口：灯珠面与背面。
更多：[竖排正反面](../hardware/photos/ring-front-back-vertical.webp) ·
[PCB 尺寸标注](../hardware/photos/ring-dimensions.webp)。

## 物料清单

- ESP32-C3 开发板（已验证 4 MB Flash；原生 USB-Serial/JTAG）。
- WS2812B 灯环或灯条，1–300 颗（默认 24 颗灯环），5 V。
- 按灯珠数量配 5 V 电源：24 颗全白约 1.44 A，60 颗约 3.6 A（**不要**用 3.3 V 给灯珠供电）。
- DIN 串联 330 Ω 电阻；建议用 74AHCT125 做 3.3 V → 5 V 电平转换。
- 灯环电源两端并 1000 µF 电解电容 + 0.1 µF 陶瓷电容；共地。

## 接线

| 信号 | 连接 |
|---|---|
| 灯环 DIN | ESP32-C3 的 **GPIO10** |
| 板载 LED | GPIO3（当前未驱动） |
| 灯环 5V | 外接 5 V 电源正极 |
| 灯环 GND | 电源负极 + ESP32 GND |
| 灯环 DOUT | 单条灯链不接 |

避开 strapping 引脚 GPIO2/8/9 和 USB 引脚 GPIO18/19。本版本用 GPIO10 作为数据脚；
如果你的板子不同，改 `config.h` 里的 `LED_GPIO`。

## 固件结构

```text
firmware/esp32/agentring_ring/
├── agentring_ring.ino   setup/loop, provisioning, portal routes, serial commands
├── leds.h / leds.cpp    RMT WS2812B output and offline/config fallbacks
├── portal_ui.h/.cpp     captive-portal HTML、Wi-Fi 与灯珠几何
├── identity.h/.cpp      MAC 派生 ring id、mDNS 主机/实例名、配网 AP SSID
├── ring_client.h/.cpp   mDNS 发现、hello 握手、配对状态机、TCP 帧流
├── geometry.h/.cpp      NVS 里的灯珠数与灯环/灯条形态
└── config.h             optional compile-time Wi-Fi, static host, GPIO, timing
```

Wi-Fi 在运行时配置，不编译进固件：

- 启动时从 NVS 读取凭据（没有时用 `config.h` 里的 `WIFI_SSID` / `WIFI_PASS` 作为编译期
  后备）。完全没有凭据时，设备会立刻开一个名为 `AgentRing-<ring_id>`（8 位 hex，
  channel 6）的 SoftAP，并在 `http://192.168.4.1/` 提供配网页面；有凭据但连不上时会先
  重试 120 秒（`AGENTRING_PORTAL_AFTER_MS`），之后才回退到配网页面。
- 配网页面会扫描 2.4 GHz 网络，可以按编号选择，也可以手动输入隐藏 SSID；同时选择灯的
  形态与灯珠数（默认 24 颗灯环），保存后关闭热点。
- 串口后备配置，115200 波特率：

```text
wifi / wifi set serial provisioning
wifi portal     start the SoftAP again
wifi status     show SSID / IP / RSSI / MAC（配网页面开着时还显示 portal 地址）
wifi clear      erase saved Wi-Fi
pair            show pairing state（别名 pair status）
pair clear      clear pairing and restart
geometry        show pixel count and shape
geometry 60 strip   set 1–300 pixels, ring or strip (persisted in NVS)
info            firmware、ring id、配对状态、LED 引脚/数量/形态、帧间隔、Wi-Fi 状态
reboot
help            list the serial commands
```

`config.h` 仍支持 `WIFI_SSID` / `WIFI_PASS` 作为编译期后备（空值或占位符会被忽略）。
`AP_PASSWORD` 留空表示配网热点无密码；需要密码就填上。

## 编译与烧录

普通用户请用官网[网页刷写器](https://ainx.ink/agentring/flash/)刷空白板；下面的编译流程
面向固件开发。使用 Arduino IDE 2.x（**esp32 by Espressif 3.x**），或 IDE 自带的 CLI：

```sh
CLI="/Applications/Arduino IDE.app/Contents/Resources/app/lib/backend/resources/arduino-cli"
FQBN="esp32:esp32:esp32c3:CDCOnBoot=cdc,PartitionScheme=min_spiffs"

"$CLI" compile --fqbn "$FQBN" firmware/esp32/agentring_ring
"$CLI" upload -p /dev/cu.usbmodemXXXX --fqbn "$FQBN" firmware/esp32/agentring_ring
```

- 原生 USB 口上的 `Serial` 需要 **USB CDC On Boot: Enabled**。
- **min_spiffs** 提供两个 1.92 MB app 槽用于 Wi-Fi OTA；固件约占 55%。
- 板子会自动复位进 ROM 引导程序；如果上传卡在“Connecting…”，按住 BOOT 再点一下 RST。
- `Serial` 为 115200。启动横幅会打印 `AgentRing ring firmware`、`fw: 0.10.5  ring id: …`、
  `LED: GPIO10 x24 (ring), frame 33ms` 和命令列表。

## 排错

| 现象 | 检查 |
|---|---|
| 灯环不亮 | 5 V 电源、共地、DIN 是否在 GPIO10、330 Ω 电阻，以及串口 `info` |
| 灯环一直是蓝色呼吸，不显示 agent 颜色 | 蓝呼吸 = 未配对：打开 App **配对灯环…** 窗口；已配对但仍蓝呼吸时 `curl http://<mac>:7801/health`，`streamClients` 应为 1、`streamFrames` 约 30/s 增长，防火墙放行 TCP 7802 |
| 配对窗口里没有候选灯环 | Mac 与灯环在同一 2.4 GHz 网段、允许 mDNS 组播、AP 未开 client isolation；用 `dns-sd -B _agentring._tcp local.` 与 `ping <ring-ip>` 诊断；旧固件先升级 App 与固件 |
| 升级固件后仍不配对/仍显示旧灯环 | 0.10.0 之前的固件不发 v2 hello；在 App 里 OTA 到 0.10.0 或更高（当前 0.10.5）后重新打开配对窗口 |
| 换了 Mac 的位置后灯环找不到 | mDNS 会选同网段的 IPv4；如果 Mac 换了网络或组播被过滤，在 `config.h` 设置 `AGENTRING_HOST` 并重新编译固件 |
| 配网页面没有弹出 | 连到 `AgentRing-<ring_id>`，手动打开 `http://192.168.4.1/` |
| 烧录找不到板子 | 重插 USB；换数据线；检查 `/dev/cu.usbmodem*` |
| 颜色看起来是红绿互换的 | 确认 RGB → GRB 转换；代码对 WS2812B 用的是 GRB |
| 服务重启后灯环卡住 | 固件会因一次短读断开帧流并自动重连；在 `/health` 里确认 `streamClients=1` 且 `streamFrames` 在增长 |
| 灯环卡顿或闪烁 | 先确认 `streamClients=1`、`streamFrames` ≈30/s；帧流稳定的情况下，检查 5 V 电源/地、330 Ω 数据电阻和电平转换，也可以调低 `currentLimitMa` |

## 外壳

灯环和 ESP32-C3 板子的可打印 V5 外壳在 [`hardware/enclosure/v5/`](../hardware/enclosure/v5/)：
两个可直接打印的 STL、Blender 源文件、预览渲染图和打印/装配说明。
细节见 [hardware/README.zh.md](../hardware/README.zh.md)。

## 安全

灯珠全白时每颗约 60 mA（24 颗约 1.44 A，60 颗约 3.6 A）。请按灯链长度配独立的
5 V 电源，保持 ESP32 与灯珠共地，绝不要用 3.3 V 给灯珠供电。
