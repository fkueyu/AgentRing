// geometry.cpp — NVS-backed pixel count and ring/strip shape.

#include <Preferences.h>

#include "config.h"
#include "geometry.h"

static uint16_t s_count = LED_DEFAULT_COUNT;
static uint8_t s_shape = LED_SHAPE_RING;

static uint16_t clampCount(uint16_t value) {
  if (value < 1) return 1;
  if (value > LED_MAX_COUNT) return LED_MAX_COUNT;
  return value;
}

void geometryBegin() {
  Preferences prefs;
  if (prefs.begin("geometry", true)) {
    s_count = clampCount(prefs.getUShort("pixels", LED_DEFAULT_COUNT));
    uint8_t shape = prefs.getUChar("shape", LED_SHAPE_RING);
    s_shape = shape == LED_SHAPE_STRIP ? LED_SHAPE_STRIP : LED_SHAPE_RING;
    prefs.end();
  }
  Serial.printf("geometry: %u x WS2812B (%s)\n", (unsigned)s_count, geometryShapeName());
}

uint16_t geometryCount() {
  return s_count;
}

LedShape geometryShape() {
  return (LedShape)s_shape;
}

bool geometryIsStrip() {
  return s_shape == LED_SHAPE_STRIP;
}

const char *geometryShapeName() {
  return s_shape == LED_SHAPE_STRIP ? "strip" : "ring";
}

bool geometrySet(uint16_t pixels, LedShape shape, bool persist) {
  uint16_t next = clampCount(pixels);
  uint8_t nextShape = shape == LED_SHAPE_STRIP ? LED_SHAPE_STRIP : LED_SHAPE_RING;
  bool changed = next != s_count || nextShape != s_shape;
  s_count = next;
  s_shape = nextShape;
  if (persist) {
    Preferences prefs;
    if (prefs.begin("geometry", false)) {
      prefs.putUShort("pixels", s_count);
      prefs.putUChar("shape", s_shape);
      prefs.end();
    }
  }
  return changed;
}
