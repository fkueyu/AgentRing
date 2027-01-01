// leds.cpp — WS2812B RMT output and offline/config-mode fallbacks.
//
// The pixel count and the ring/strip shape are runtime values (geometry.h), so
// the same image drives a 24-LED ring, a longer strip, or anything in between.
// Buffers are sized for LED_MAX_COUNT; only geometryCount() pixels are sent.

#include <Arduino.h>
#include <math.h>

#include "driver/rmt_tx.h"
#include "config.h"
#include "geometry.h"
#include "leds.h"

static rmt_channel_handle_t s_channel = nullptr;
static rmt_encoder_handle_t s_encoder = nullptr;
static uint8_t s_grb[LED_MAX_COUNT * 3];

void ledsBegin() {
  rmt_tx_channel_config_t tx = {};
  tx.gpio_num = (gpio_num_t)LED_GPIO;
  tx.clk_src = RMT_CLK_SRC_DEFAULT;
  tx.resolution_hz = 10 * 1000 * 1000;  // 10 MHz -> 0.1us/tick
  tx.mem_block_symbols = 64;
  tx.trans_queue_depth = 2;
  ESP_ERROR_CHECK(rmt_new_tx_channel(&tx, &s_channel));

  rmt_bytes_encoder_config_t bytes = {};
  bytes.bit0.level0 = 1; bytes.bit0.duration0 = 3;  // T0H 0.3us
  bytes.bit0.level1 = 0; bytes.bit0.duration1 = 9;  // T0L 0.9us
  bytes.bit1.level0 = 1; bytes.bit1.duration0 = 9;  // T1H 0.9us
  bytes.bit1.level1 = 0; bytes.bit1.duration1 = 3;  // T1L 0.3us
  bytes.flags.msb_first = 1;
  ESP_ERROR_CHECK(rmt_new_bytes_encoder(&bytes, &s_encoder));
  ESP_ERROR_CHECK(rmt_enable(s_channel));
}

// 输入 RGB，输出 GRB（WS2812B 的字节序），只发送当前 geometry 的颗数。
void ledsShow(const uint8_t *rgb) {
  uint16_t count = geometryCount();
  for (uint16_t i = 0; i < count; i++) {
    s_grb[i * 3 + 0] = rgb[i * 3 + 1];
    s_grb[i * 3 + 1] = rgb[i * 3 + 0];
    s_grb[i * 3 + 2] = rgb[i * 3 + 2];
  }
  rmt_transmit_config_t tx = {};
  tx.loop_count = 0;
  rmt_transmit(s_channel, s_encoder, s_grb, (size_t)count * 3, &tx);
  rmt_tx_wait_all_done(s_channel, 50);
}

// 断网兜底：暗蓝慢呼吸，至少看得出设备还活着。
void showOffline(uint32_t now) {
  static uint8_t rgb[LED_MAX_COUNT * 3];
  uint16_t count = geometryCount();
  float phase = (now % 4000) / 4000.0f;
  float level = 0.04f + 0.10f * (0.5f + 0.5f * sinf(phase * 2 * PI));
  for (uint16_t i = 0; i < count; i++) {
    rgb[i * 3 + 0] = (uint8_t)(30 * level);
    rgb[i * 3 + 1] = (uint8_t)(45 * level);
    rgb[i * 3 + 2] = (uint8_t)(160 * level);
  }
  ledsShow(rgb);
}

// 配网模式：紫色呼吸，和断网（蓝色）区分开。
void showConfigMode(uint32_t now) {
  static uint8_t rgb[LED_MAX_COUNT * 3];
  uint16_t count = geometryCount();
  float phase = (now % 2000) / 2000.0f;
  float level = 0.08f + 0.25f * (0.5f + 0.5f * sinf(phase * 2 * PI));
  for (uint16_t i = 0; i < count; i++) {
    rgb[i * 3 + 0] = (uint8_t)(110 * level);
    rgb[i * 3 + 1] = (uint8_t)(45 * level);
    rgb[i * 3 + 2] = (uint8_t)(190 * level);
  }
  ledsShow(rgb);
}

// 当前该显示哪种兜底动画：配网模式紫色，其余蓝色。
void showStatus(uint32_t now, bool portal) {
  if (portal) {
    showConfigMode(now);
  } else {
    showOffline(now);
  }
}

// ---------------------------------------------------------------------------
// Startup / connectivity animations.

void ledsOff() {
  static const uint8_t black[LED_MAX_COUNT * 3] = {};
  ledsShow(black);
}

// Ring: two fast laps with a soft comet tail. Strip: one end-to-end sweep.
void showBootAnimation() {
  static uint8_t rgb[LED_MAX_COUNT * 3];
  uint16_t count = geometryCount();
  if (count == 0) return;
  const uint32_t duration = 1500;
  uint32_t start = millis();
  const float tail = 6.0f;
  bool strip = geometryIsStrip();
  while (true) {
    uint32_t elapsed = millis() - start;
    if (elapsed >= duration) break;
    float progress = (float)elapsed / (float)duration;
    float head = strip ? (progress * (count + 6) - 3) : (progress * 2.0f * count);
    float fade = progress > 0.86f ? (1.0f - progress) / 0.14f : 1.0f;
    for (uint16_t i = 0; i < count; i++) {
      float delta;
      if (strip) {
        delta = (float)i - head;
      } else {
        delta = (float)i - fmodf(head, (float)count);
        if (delta > count / 2.0f) delta -= count;
        if (delta < -count / 2.0f) delta += count;
      }
      float glow = expf(-(delta * delta) / (2.0f * 0.7f * 0.7f));
      float trail = 0.0f;
      if (delta < 0) {
        float x = 1.0f + delta / tail;
        if (x > 0) trail = x * x * (3.0f - 2.0f * x);
      }
      float level = fmaxf(glow, trail * 0.72f) * fade;
      float white = glow;
      rgb[i * 3 + 0] = (uint8_t)((22 + 125 * white) * level);
      rgb[i * 3 + 1] = (uint8_t)((95 + 135 * white) * level);
      rgb[i * 3 + 2] = (uint8_t)((235 + 20 * white) * level);
    }
    ledsShow(rgb);
    delay(16);
  }
  ledsOff();
}

// Ring: two opposing cyan dots patrol. Strip: one dot bounces between the ends.
void showWifiConnecting(uint32_t now) {
  static uint8_t rgb[LED_MAX_COUNT * 3];
  uint16_t count = geometryCount();
  if (count == 0) return;
  bool strip = geometryIsStrip();
  float head = fmodf(now / 1000.0f * 0.75f, 1.0f) * count;
  const float tail = 4.5f;
  for (uint16_t i = 0; i < count; i++) {
    float level = 0.0f;
    if (strip) {
      float span = (float)count;
      float phase = fmodf(now / 1000.0f * 0.75f, 2.0f * span);
      float position = phase <= span ? phase : 2.0f * span - phase;
      float delta = (float)i - position;
      level = expf(-(delta * delta) / (2.0f * 0.7f * 0.7f));
    } else {
      for (int side = 0; side < 2; side++) {
        float h = fmodf(head + side * (count / 2.0f), (float)count);
        float delta = (float)i - h;
        if (delta > count / 2.0f) delta -= count;
        if (delta < -count / 2.0f) delta += count;
        float glow = expf(-(delta * delta) / (2.0f * 0.55f * 0.55f));
        float trail = 0.0f;
        if (delta < 0) {
          float x = 1.0f + delta / tail;
          if (x > 0) trail = x * x * (3.0f - 2.0f * x);
        }
        level = fmaxf(level, fmaxf(glow, trail * 0.6f));
      }
    }
    float brightness = 0.10f + 0.72f * level;
    rgb[i * 3 + 0] = (uint8_t)(24 * brightness);
    rgb[i * 3 + 1] = (uint8_t)(150 * brightness);
    rgb[i * 3 + 2] = (uint8_t)(255 * brightness);
  }
  ledsShow(rgb);
}

// A short green confirmation before the app link takes over.
void showWifiConnected() {
  static uint8_t rgb[LED_MAX_COUNT * 3];
  uint16_t count = geometryCount();
  const uint32_t duration = 620;
  uint32_t start = millis();
  while (millis() - start < duration) {
    float p = (millis() - start) / (float)duration;
    float level = 0.08f + 0.5f * (0.5f + 0.5f * sinf(p * 2.0f * PI * 2.0f));
    for (uint16_t i = 0; i < count; i++) {
      rgb[i * 3 + 0] = (uint8_t)(40 * level);
      rgb[i * 3 + 1] = (uint8_t)(220 * level);
      rgb[i * 3 + 2] = (uint8_t)(110 * level);
    }
    ledsShow(rgb);
    delay(20);
  }
}

// App link lost: one soft amber comet laps the ring every 3 s, used for 30 s
// and then turned off. The old version filled the whole ring with breathing
// amber, which read like an alarm and was easy to confuse with "waiting".
void showLinkLost(uint32_t now) {
  static uint8_t rgb[LED_MAX_COUNT * 3];
  uint16_t count = geometryCount();
  if (count == 0) return;
  const uint32_t lapMs = 3000;
  float head = (float)((now % lapMs) / (float)lapMs) * (float)count;
  float tail = (float)count / 5.0f;
  for (uint16_t i = 0; i < count; i++) {
    float delta = head - (float)i;
    while (delta < 0) delta += (float)count;
    float level = 0.035f;
    if (delta <= tail) level += 0.36f * (1.0f - delta / tail);
    rgb[i * 3 + 0] = (uint8_t)(255 * level);
    rgb[i * 3 + 1] = (uint8_t)(170 * level);
    rgb[i * 3 + 2] = (uint8_t)(40 * level);
  }
  ledsShow(rgb);
}

// 未配对空闲：蓝色呼吸，约 2 s 周期，提示“等 Mac 来配对”。
// 和断网（4 s 深蓝）、配网（紫）区分开，亮度也保持在同量级。
void showPairingWait(uint32_t now) {
  static uint8_t rgb[LED_MAX_COUNT * 3];
  uint16_t count = geometryCount();
  float phase = (now % 2000) / 2000.0f;
  float level = 0.05f + 0.28f * (0.5f + 0.5f * sinf(phase * 2.0f * PI));
  for (uint16_t i = 0; i < count; i++) {
    rgb[i * 3 + 0] = (uint8_t)(18 * level);
    rgb[i * 3 + 1] = (uint8_t)(95 * level);
    rgb[i * 3 + 2] = (uint8_t)(255 * level);
  }
  ledsShow(rgb);
}

// 白闪 times 次；亮 170 而不是 255，避免整环瞬间电流过大（同现有动画量级）。
static void flashWhite(uint8_t times, uint32_t onMs, uint32_t offMs) {
  static uint8_t rgb[LED_MAX_COUNT * 3];
  uint16_t count = geometryCount();
  for (uint16_t i = 0; i < count; i++) {
    rgb[i * 3 + 0] = 170;
    rgb[i * 3 + 1] = 170;
    rgb[i * 3 + 2] = 170;
  }
  for (uint8_t f = 0; f < times; f++) {
    ledsShow(rgb);
    delay(onMs);
    ledsOff();
    delay(offMs);
  }
}

// 配对成功：白闪 3 次（3 × 250 ms 亮 + 250 ms 灭 ≈ 1.5 s）。
void showPairingDone() {
  flashWhite(3, 250, 250);
}

// POST /identify：白闪 5 次（5 × 300 ms 亮 + 300 ms 灭 ≈ 3 s）。
void showIdentifyFlash() {
  flashWhite(AGENTRING_IDENTIFY_FLASHES, 300, 300);
}
