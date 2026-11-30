// leds.h — LED output used by the sketch.

#pragma once

#include <stdint.h>

void ledsBegin();
void ledsShow(const uint8_t *rgb);
void ledsOff();
void showBootAnimation();
void showWifiConnecting(uint32_t now);
void showWifiConnected();
void showLinkLost(uint32_t now);
void showOffline(uint32_t now);
void showConfigMode(uint32_t now);
void showStatus(uint32_t now, bool portal);
/// 未配对空闲：蓝色呼吸（约 2 s 周期），提示用 App 配对。
void showPairingWait(uint32_t now);
/// 配对成功：白闪 3 次（约 1.5 s）。
void showPairingDone();
/// POST /identify：白闪 5 次（约 3 s）。
void showIdentifyFlash();
