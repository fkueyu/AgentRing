# 安全策略

[中文](SECURITY.zh.md) · [English](SECURITY.md)

## 支持版本

| 版本 | 是否支持 |
|---|---|
| 0.10.x | 是 |
| 0.9.x | 否 |
| 0.4.x | 否 |
| 0.2.x | 否 |
| 0.1.x | 否 |

## 报告漏洞

安全漏洞请不要开公开 issue。请使用仓库的私有安全公告表单，或通过仓库资料页上列出的地址
联系维护者。请说明受影响的组件（service、App、DSH 插件或固件）、最小复现步骤和影响。

## 威胁模型

AgentRing 是本地优先的工具，不是互联网服务。

- 内嵌服务的 HTTP 只绑 `127.0.0.1:7801`（loopback）；只读原始帧流绑
  `0.0.0.0:7802`，供 ESP32 连接。所有 HTTP 路由（包括 `/state`、`/config`、`/sources`
  和 preview 修改）都只接受 loopback。没有鉴权，也没有 TLS。
- `/sources` 会向 loopback 客户端暴露本地安装路径和 profile 名称。
  `POST /sources/<id>/install` 在当前构建返回 `501`；hooks 用仓库里的
  `scripts/install-*-hooks.mjs` 安装，只合并 AgentRing 自己的条目，并在修改前写时间戳
  备份。
- `POST /preview` / `DELETE /preview` 会临时覆盖灯环显示的内容。本机任何进程都可以调用，
  覆盖最迟会在 TTL 到期后失效。
- 不要把 `7801`/`7802` 端口暴露到公网或不可信网络。如果需要远程访问，请把它们放到带
  鉴权和 TLS 的 VPN/反向代理后面。
- 固件配网 AP 默认开放，且只在设备没有可用 Wi-Fi 配置时存在。想要加密的配网 AP，可在
  `firmware/esp32/agentring_ring/config.h` 里设置 `AP_PASSWORD`。
- 局域网协议不加密。灯环配对只防误配和串台，不防同一网络里的主动攻击。灯环 HTTP 接口
  （OTA、几何、识别、解绑）共用一个编译进固件和 App 的 `X-AgentRing-Token` 常量，能读到
  本仓库的人都能知道它。
- 配对 secret 以明文存放在 `~/.agentring/` 或 `~/Library/Application Support/AgentRing/`
  的 `rings.json` 里（依赖用户文件权限）。能读到该文件或把它拷到另一台 Mac 的人，可以
  冒充这台 Mac 连接它的灯环。
- Wi-Fi 凭据以明文存放在 ESP32 NVS 中，这是 Arduino/ESP-IDF 配网的常规做法。能物理接触
  开发板的人可以读取或替换它们。
- DSH 插件只向 `127.0.0.1` 发送生命周期元数据（来源、会话 id、cwd、工具名和状态），
  不发送 prompt、文件内容或模型输出。
