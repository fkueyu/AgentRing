# 固件

[中文](README.zh.md) · [English](README.md)

`esp32/agentring_ring/` 是驱动 24 颗 WS2812B 灯环的 ESP32-C3 Arduino 工程（sketch）。
它拆成了几个小模块：

| 文件 | 职责 |
|---|---|
| `agentring_ring.ino` | 初始化/主循环、Wi-Fi 配网页面、串口命令 |
| `leds.h` / `leds.cpp` | RMT 输出和离线/配置模式兜底 |
| `portal_ui.h` / `portal_ui.cpp` | 配网页面 HTML |
| `ring_client.h` / `ring_client.cpp` | mDNS 发现和持久 TCP 帧流 |
| `config.h` | 板子/主机/时序默认值 |

- LED 数据：**GPIO10**
- 板载 LED：GPIO3（未驱动）
- 帧格式：来自内嵌服务 TCP 帧流（端口 7802）的 72 字节 RGB
- Wi-Fi：NVS 凭据 + SoftAP/配网页面；串口后备

接线、供电、编译和烧录说明见 [docs/hardware.zh.md](../docs/hardware.zh.md)。


## OTA 更新

App Store 版使用 `min_spiffs` 分区：两个 1.5 MB app 槽加 OTA 数据扇区。固件在
`:8080` 上提供带 token 的 `POST /ota`，接收原始 app 镜像并写入非活动槽；
`GET /version` 返回 `AGENTRING_FW_VERSION`。macOS App 使用官网 manifest 镜像，
上传前校验 SHA-256。从旧 `huge_app` 迁移需要一次 USB 重刷，之后只走 Wi-Fi。

## 发布构建与托管

App 从官网下载 USB 镜像。下面的脚本会生成普通 app 镜像、完整恢复镜像和 SHA-256 manifest：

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
