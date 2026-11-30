// geometry.h — how many WS2812B pixels the build drives and how they are arranged.
//
// The count and shape are stored in NVS so one firmware image serves a 24-LED
// ring, a longer strip, or any ring in between. The provisioning portal and the
// serial `geometry` command write it; the stream hello reports it to the app.

#pragma once

#include <Arduino.h>

enum LedShape : uint8_t {
  LED_SHAPE_RING = 0,
  LED_SHAPE_STRIP = 1,
};

void geometryBegin();
uint16_t geometryCount();
LedShape geometryShape();
bool geometryIsStrip();
const char *geometryShapeName();
/// Returns true when the count or shape changed.
bool geometrySet(uint16_t pixels, LedShape shape, bool persist);
