# 固件

[中文](README.zh.md) · [English](README.md)

`esp32/agentring_ring/` 是驱动 1–300 颗 WS2812B（灯环或灯条，默认 24 颗灯环）的
ESP32-C3 Arduino 工程（sketch）。它拆成了几个小模块：

| 文件 | 职责 |
|---|---|
| `agentring_ring.ino` | 初始化/主循环、Wi-Fi 配网页面、串口命令 |
| `leds.h` / `leds.cpp` | RMT 输出和离线/配置模式兜底 |
| `portal_ui.h` / `portal_ui.cpp` | 配网页面 HTML |
| `identity.h` / `identity.cpp` | MAC 派生 `ring_id`、mDNS 主机/实例名、配网 AP SSID |
| `ring_client.h` / `ring_client.cpp` | mDNS 发现、hello 握手、配对状态机、持久 TCP 帧流 |
| `geometry.h` / `geometry.cpp` | NVS 里的灯珠数与灯环/灯条形态 |
| `config.h` | 板子/主机/时序默认值 |

- LED 数据：**GPIO10**
- 板载 LED：GPIO3（未驱动）
- 帧格式：来自内嵌服务 TCP 帧流（端口 7802）的 `颗数 × 3` 字节 RGB；
  连接时会上报颗数与形态
- 几何：存在 NVS，在配网页面或串口 `geometry 60 strip` 设置（默认 24 颗灯环）
- Wi-Fi：NVS 凭据 + SoftAP/配网页面；串口后备
- 配对：固件 0.10.0 起首次使用在 App 里配对一次（Mac 下发 secret 存 NVS）；未配对时
  蓝呼吸并可见于配对窗口；10 秒内连续断电重插 3 次清除配对；串口 `pair` / `pair clear`
- LED 反馈：开机两圈快闪、两颗青点找 Wi-Fi、1.5 秒没有新帧开始画琥珀色断联彗星、
  30 秒后熄灭直到帧流恢复；刚配对成功的 5 秒内保持熄灭等待重连

接线、供电、编译和烧录说明见 [docs/hardware.zh.md](../docs/hardware.zh.md)。


## OTA 更新

App Store 版使用 `min_spiffs` 分区：两个 1.92 MB app 槽加 OTA 数据扇区。固件在
`:8080` 上提供带 token 的 `POST /ota`，接收原始 app 镜像并写入非活动槽；
`GET /version` 返回 `AGENTRING_FW_VERSION`（当前 `0.10.5`）。macOS App 使用官网
manifest 镜像，上传前校验 SHA-256。从旧 `huge_app` 迁移需要一次 USB 重刷，之后只走
Wi-Fi。

## 配对接口

| 方法与路径 | 说明 |
|---|---|
| `GET /pair` | `{"id":"65123456","host":"<pair_host>","paired":true,"fw":"0.10.5"}` |
| `POST /identify` | 闪灯 5 次，回 `{"ok":true}`（需 `X-AgentRing-Token`） |
| `POST /unpair` | 清除配对，1 秒后重启（需 token） |

协议细节见 [docs/pairing.zh.md](../docs/pairing.zh.md)。

## 几何接口

灯环的局域网服务（8080 端口）把灯珠几何开放给 App 和脚本：

```text
GET  /geometry                        -> {"pixels":24,"shape":"ring"}
POST /geometry?pixels=60&shape=strip  -> 写入 NVS 并重置帧流
```

`POST` 需要与 OTA 相同的 `X-AgentRing-Token`。App 里的入口是灯环行菜单的
**修改灯珠…**（尚未配对任何灯环时是 **灯珠** 行），写入后会自动回读。

## 发布构建与托管

App 通过 Wi-Fi OTA 下载官网镜像（网页刷写器也用同一批镜像刷空白板）。下面的脚本会
生成普通 app 镜像、完整恢复镜像和 SHA-256 manifest：

```sh
node scripts/build-firmware.mjs --public-dir ../web/public/agentring/firmware
```

输出 `manifest.json`、`agentring-<version>-app.bin`（偏移 `0x10000`，保留 NVS/Wi-Fi）
和 `agentring-<version>-merged.bin`（偏移 `0x0`，空白板/恢复）。manifest 发布地址为
`https://ainx.ink/agentring/firmware/manifest.json`。

编译检查：

```sh
arduino-cli compile \
  --fqbn "esp32:esp32:esp32c3:CDCOnBoot=cdc,PartitionScheme=min_spiffs" \
  esp32/agentring_ring
```
