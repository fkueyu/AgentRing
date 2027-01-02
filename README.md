<p align="center"><img src="macos/Resources/Logo.png" width="112" alt="AgentRing"></p>

# AgentRing

[中文](README.md) · [English](README.en.md) · [官网](https://ainx.ink/agentring/)

把 AI agent 的实时状态变成桌上的灯：一个 macOS 菜单栏 App，加一块 ESP32-C3 灯环或灯条。

[官网](https://ainx.ink/agentring/) · [网页刷写器](https://ainx.ink/agentring/flash/) · [安装](docs/installation.zh.md) · [使用](docs/usage.zh.md)

> **GitHub 只提供源代码与文档，不发布编译产物。**
> App 从 Mac App Store 安装；固件用官网网页刷写器刷入，之后在 App 里通过 Wi-Fi 更新。

![预览](docs/images/settings-preview.png)

## 下载 App

- **Mac App Store**：即将上线，上线后在此更新链接。
- 系统要求：macOS 14 或更高。
- 没有灯环也能体验：**通用 → 偏好 → 演示模式**，用合成会话展示完整界面。
- App Store 上线前，开发者可以按[开发](docs/development.zh.md)文档从源码构建。

<!-- App Store: 上架后把“即将上线”换成 https://apps.apple.com/... 的链接。 -->

## 支持的硬件

| 项目 | 要求 |
|---|---|
| 控制器 | ESP32-C3，4 MB Flash，原生 USB（免驱，USB-C 数据线） |
| 灯 | WS2812B 灯环或灯条，1–300 颗；默认 24 颗灯环 |
| 接线 | DIN → **GPIO10**；灯珠独立 5 V 供电、共地；330 Ω 串阻，建议 3.3 → 5 V 电平转换 |
| 供电 | 每颗全白约 60 mA：24 颗约 1.44 A，60 颗约 3.6 A |
| 外壳 | V5 3D 打印外壳：[hardware/enclosure/v5](hardware/enclosure/v5/) |
| 固件 | 0.10.0+（配对需要；当前 0.10.5；旧固件仍可免配收帧）；首次刷写用网页刷写器，之后 App 内 Wi-Fi OTA |

没有预刷好的控制器也可以自己搭：任意带原生 USB 的 ESP32-C3 板 + 一条 WS2812B
灯环/灯条即可。灯环/灯条与 Mac 需要在同一个 2.4 GHz 网络。

## 使用

1. **刷固件**：用 Chrome 或 Edge 打开[网页刷写器](https://ainx.ink/agentring/flash/)，
   USB-C 连接控制器，按提示安装。只有空白板需要这一步。
2. **配网**：上电后连接 `AgentRing-<ring_id>` 热点，打开 `http://192.168.4.1/`，选择
   2.4 GHz Wi-Fi，并确认灯的形态（灯环/灯条）与灯珠数。
3. **安装 App**：从 Mac App Store 安装并打开，菜单栏出现图标；灯环会自动发现。首次使用在 **通用 → 灯环 → 配对灯环…** 完成一次配对（多台 Mac / 多个灯环各连各的）。
4. **接入 agent**：**来源** 页只展示检测到的接入状态；接入文件在 App 沙盒之外，用仓库命令
   安装——DSH 插件执行 `dsh plugin --profile desktop add "$PWD/packages/dsh-plugin"`，
   Codex / Claude Code / WorkBuddy 分别执行 `npm run install:codex` /
   `install:claude` / `install:workbuddy`。App 不会修改你的配置。
5. **调灯**：**灯光** 页调亮度、配色、动效与待机；**预览** 页显示的就是灯环收到的同一帧。
6. **升级固件**：**通用 → 灯环 → 固件更新**，先点 **检查更新**，再点 **更新固件**（显示下载与写入进度）。更新写入备用分区，保留 Wi-Fi 与几何配置。

完整步骤见[安装](docs/installation.zh.md)；界面和日常使用见[使用](docs/usage.zh.md)；配对协议见[配对](docs/pairing.zh.md)。

## 硬件与外壳

- 接线、供电、配网和排错：[硬件文档](docs/hardware.zh.md)
- V5 外壳（STL、Blender 源文件、打印/装配说明）：
  [hardware/enclosure/v5](hardware/enclosure/v5/)
- 仓库只保留 V5 一个外壳版本，旧版本已移除。

## 源码与开发

本仓库只提供源代码和文档，不提供 App/固件的编译产物。目录结构：

```text
macos/AgentRingCore/      Swift 状态机、配置、几何与帧渲染
macos/Sources/AgentRing/  SwiftUI App 与内嵌 HTTP/TCP 服务
macos/AppStore/           App Store 截图与元数据
packages/dsh-plugin/      DeepSeek Harness 插件
firmware/esp32/           ESP32-C3 固件
hardware/enclosure/v5/    V5 3D 打印外壳
scripts/                  hook shim、hook 安装器与构建/发布脚本
tools/                    本地调试工具（ASCII 灯环、PNG 渲染）
docs/                     安装、使用、配对、架构、配置、决策、硬件、开发
```

开发与构建（需要 Xcode 27 / Swift 6）：

```sh
swift test --package-path macos/AgentRingCore
./macos/build.sh
```

完整说明见[开发](docs/development.zh.md)；提交前读 [CONTRIBUTING.md](CONTRIBUTING.md)。

## 链接

- 官网：<https://ainx.ink/agentring/>
- 网页刷写器：<https://ainx.ink/agentring/flash/>
- 支持：<https://ainx.ink/agentring/support/>
- 隐私：<https://ainx.ink/agentring/privacy/>
- 更新日志：[CHANGELOG.md](CHANGELOG.md)
- 许可证：MIT，见 [LICENSE](LICENSE)
