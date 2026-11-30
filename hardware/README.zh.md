# 外壳

[中文](README.zh.md) · [English](README.md)

用于 64 mm、24 颗 WS2812B 灯环及其 ESP32-C3 板子的可打印外壳。
**仓库只保留 V5 一个版本。**

## 照片

![24 颗 WS2812B 灯环正面与背面](photos/ring-front-back.webp)

24 颗 WS2812B 灯环、ESP32-C3 板与 USB-C 接口：灯珠面与背面。
更多：[竖排正反面](photos/ring-front-back-vertical.webp) ·
[PCB 尺寸标注](photos/ring-dimensions.webp)。

## V5

V5 是这套结构最后一档 0.60 mm 压缩：一体外壳 + 1.80 mm 顶盖 + R1.50 圆角、卡扣底板、
USB-C 胶壳凹槽。灯珠到盖板的空气间距 2.00 mm，总高 12.80 mm；灯板以下已经没有余量
（座下间隙 0.50、胶壳口型 7.40）。

- 环向起伏 27.7 %：隔一层盖板仍能看清灯珠颗粒。
- 不设易拆口：底板底面是完整平面，装好后正常不用拆（卡扣依然免胶固定）。
- 约 20 cm³ / 24 g。
- 打印：外壳反过来打（外观顶面贴板，无桥），底板底面贴板打，承板筒朝上。卡扣建议
  PETG，PLA 也能用，但拆几次会变松。
- 装配：灯板放在承板筒上，整套从下方推进外壳，直到卡扣“咔”一声。

![V5 预览](enclosure/v5/AgentRing_Enclosure_V5_Preview.png)

## 文件

`enclosure/v5/` 包含可直接打印的 STL（`01_Body_V5`、`02_BottomPlate_V5`）、Blender 源文件
（`AgentRing_Enclosure_V5.blend`）、预览渲染图、压缩包，以及打印/装配说明（中文
`打印与装配.txt`，英文 `Printing and Assembly.txt`）。`build_enclosure.py` 可在 Blender
中重新生成模型；`optics/` 是 V5 光学数据的复现脚本。

STL 单位为毫米，已经按 100 % 比例摆好打印方向。外壳对应 64 mm 的灯环板、板厚 1.6 mm，
PCB 到 USB-C 壳顶 6.5 mm。
