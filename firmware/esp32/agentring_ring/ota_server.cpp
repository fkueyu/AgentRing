// ota_server.cpp — a tiny LAN HTTP endpoint for the ESP32-C3.
//
// The App sends a raw application image as POST /ota with X-AgentRing-Token
// and Content-Length. It is intentionally not a browser form: no multipart
// parsing, no 1 MB String in RAM. The OTA partition is selected by the Update
// library, so the running image stays intact until the transfer finishes.
//
// The same server exposes the LED geometry and pairing state for the app:
//   GET  /version                           -> "0.10.0"
//   GET  /geometry                          -> {"pixels":24,"shape":"ring"}
//   POST /geometry?pixels=60&shape=strip    -> persist to NVS, reset the stream
//   GET  /pair                              -> {"id","host","paired","fw"}
//   GET  /state                             -> 灯环视角的连接/收帧诊断 JSON
//   POST /identify                          -> flash the ring, {"ok":true}
//   POST /unpair                            -> clear pairing, reboot in 1 s
// The POST routes require X-AgentRing-Token (see docs/pairing.zh.md §9).

#include <WiFi.h>
#include <Update.h>

#include "config.h"
#include "geometry.h"
#include "identity.h"
#include "leds.h"
#include "ota_server.h"
#include "ring_client.h"

static WiFiServer s_server(AGENTRING_OTA_PORT);
static WiFiClient s_client;
static bool s_started = false;
static bool s_uploading = false;
static String s_headers;
static size_t s_length = 0;
static size_t s_received = 0;
static bool s_inBody = false;

static String queryValue(const String &query, const String &name) {
  String needle = name + "=";
  int at = query.indexOf(needle);
  if (at < 0) return "";
  int start = at + needle.length();
  int end = query.indexOf('&', start);
  if (end < 0) end = query.length();
  String value = query.substring(start, end);
  value.trim();
  return value;
}

static String geometryJson() {
  return String("{\"pixels\":") + String(geometryCount()) + ",\"shape\":\"" +
         geometryShapeName() + "\"}";
}

static String pairJson() {
  String host = ringPairHost();
  return String("{\"id\":\"") + ringId() + "\",\"host\":\"" + host +
         "\",\"paired\":" + (ringPaired() ? "true" : "false") + ",\"fw\":\"" +
         AGENTRING_FW_VERSION "\"}";
}

static void ensureServer() {
  if (!s_started) {
    s_server.begin();
    s_started = true;
  }
}

static void resetRequest() {
  s_client.stop();
  s_headers = "";
  s_length = 0;
  s_received = 0;
  s_inBody = false;
  s_uploading = false;
}

static void reply(int code, const char *body, const char *type = "text/plain") {
  if (!s_client.connected()) return;
  const char *reason = code == 200 ? "OK"
                       : (code == 400 ? "Bad Request"
                          : (code == 401 ? "Unauthorized"
                             : (code == 404 ? "Not Found" : "Error")));
  s_client.print("HTTP/1.1 ");
  s_client.print(code);
  s_client.print(" ");
  s_client.print(reason);
  s_client.print("\r\nContent-Type: ");
  s_client.print(type);
  s_client.print("\r\nContent-Length: ");
  s_client.print(strlen(body));
  s_client.print("\r\nConnection: close\r\n\r\n");
  s_client.print(body);
  s_client.flush();
}

static String headerValue(const String &headers, const String &name) {
  String lower = headers;
  lower.toLowerCase();
  String needle = name;
  needle.toLowerCase();
  int at = lower.indexOf("\r\n" + needle + ":");
  if (at < 0 && lower.startsWith(needle + ":")) at = -2;
  if (at < 0) return "";
  int start;
  if (at == -2) {
    start = needle.length() + 1;
  } else {
    start = at + 2 + needle.length() + 1;
  }
  int end = headers.indexOf("\r\n", start);
  if (end < 0) end = headers.length();
  String value = headers.substring(start, end);
  value.trim();
  return value;
}

void otaBegin() {
  ensureServer();
}

bool otaBusy() {
  return s_uploading || s_inBody;
}

void otaPoll() {
  if (WiFi.status() != WL_CONNECTED) return;
  ensureServer();

  if (!s_client || !s_client.connected()) {
    if (s_inBody) {
      Update.abort();
      Serial.println("OTA: client disconnected");
    }
    resetRequest();
    s_client = s_server.accept();
    if (!s_client) return;
    s_client.setTimeout(3);
    s_headers = "";
    Serial.println("OTA: client connected");
  }

  if (!s_inBody) {
    // Read one byte at a time: clients commonly send the headers and the first
    // bytes of the image in the same TCP segment. Reading everything that is
    // available here would swallow the image prefix into s_headers and write a
    // shifted image, which Update then rejects.
    while (s_client.available()) {
      char c = (char)s_client.read();
      s_headers += c;
      if (s_headers.endsWith("\r\n\r\n")) break;
      if (s_headers.length() >= 8192) {
        reply(413, "headers too large");
        resetRequest();
        return;
      }
    }
    if (!s_headers.endsWith("\r\n\r\n")) return;

    String head = s_headers.substring(0, s_headers.length() - 4);
    String requestLine = head.substring(0, head.indexOf("\r\n"));
    if (requestLine.startsWith("GET /pair")) {
      String body = pairJson();
      reply(200, body.c_str(), "application/json");
      resetRequest();
      return;
    }
    if (requestLine.startsWith("POST /identify")) {
      if (headerValue(head, "x-agentring-token") != AGENTRING_OTA_TOKEN) {
        reply(401, "{\"ok\":false}", "application/json");
        resetRequest();
        return;
      }
      // 先回包再闪灯：闪灯是阻塞的（约 3 s），先回复可让 App 的请求立即成功。
      reply(200, "{\"ok\":true}", "application/json");
      resetRequest();
      showIdentifyFlash();
      return;
    }
    if (requestLine.startsWith("POST /unpair")) {
      if (headerValue(head, "x-agentring-token") != AGENTRING_OTA_TOKEN) {
        reply(401, "{\"ok\":false}", "application/json");
        resetRequest();
        return;
      }
      ringPairClear();
      reply(200, "{\"ok\":true}", "application/json");
      resetRequest();
      Serial.println("pair: cleared by app, rebooting");
      delay(1000);  // 让 HTTP 响应先发完
      ESP.restart();
      return;
    }
    if (requestLine.startsWith("GET /version")) {
      reply(200, AGENTRING_FW_VERSION);
      resetRequest();
      return;
    }
    if (requestLine.startsWith("GET /state")) {
      String body = ringStatusJson();
      reply(200, body.c_str(), "application/json");
      resetRequest();
      return;
    }
    if (requestLine.startsWith("GET /geometry")) {
      String body = geometryJson();
      reply(200, body.c_str());
      resetRequest();
      return;
    }
    if (requestLine.startsWith("POST /geometry")) {
      if (headerValue(head, "x-agentring-token") != AGENTRING_OTA_TOKEN) {
        reply(401, "bad token");
        resetRequest();
        return;
      }
      String query;
      int mark = requestLine.indexOf('?');
      if (mark >= 0) {
        int space = requestLine.indexOf(' ', mark);
        query = requestLine.substring(mark + 1, space < 0 ? requestLine.length() : space);
      }
      int pixels = queryValue(query, "pixels").toInt();
      if (pixels < 1 || pixels > LED_MAX_COUNT) {
        reply(400, "invalid pixels");
        resetRequest();
        return;
      }
      String shapeText = queryValue(query, "shape");
      LedShape shape = geometryShape();
      if (shapeText == "strip") {
        shape = LED_SHAPE_STRIP;
      } else if (shapeText == "ring") {
        shape = LED_SHAPE_RING;
      } else if (shapeText.length()) {
        reply(400, "invalid shape");
        resetRequest();
        return;
      }
      geometrySet((uint16_t)pixels, shape, true);
      ringReset();
      String body = String("{\"ok\":true,") + geometryJson().substring(1);
      reply(200, body.c_str());
      resetRequest();
      return;
    }
    if (!requestLine.startsWith("POST /ota")) {
      reply(404, "not found");
      resetRequest();
      return;
    }
    if (headerValue(head, "x-agentring-token") != AGENTRING_OTA_TOKEN) {
      reply(401, "bad token");
      resetRequest();
      return;
    }
    long length = headerValue(head, "content-length").toInt();
    if (length <= 0) {
      reply(400, "missing length");
      resetRequest();
      return;
    }
    if (!Update.begin((size_t)length, U_FLASH)) {
      Serial.printf("OTA: begin failed error=%u\n", Update.getError());
      reply(500, "begin failed");
      resetRequest();
      return;
    }
    s_length = (size_t)length;
    s_received = 0;
    s_inBody = true;
    s_uploading = true;
    Serial.printf("OTA: receiving %u bytes\n", (unsigned)s_length);
    return;
  }

  uint8_t buffer[1024];
  while (s_client.available() && s_received < s_length) {
    size_t want = s_length - s_received;
    if (want > sizeof(buffer)) want = sizeof(buffer);
    int n = s_client.read(buffer, want);
    if (n <= 0) break;
    if (Update.write(buffer, (size_t)n) != (size_t)n) {
      Serial.printf("OTA: write failed error=%u\n", Update.getError());
      Update.abort();
      reply(500, "write failed");
      resetRequest();
      return;
    }
    s_received += (size_t)n;
    if ((s_received & 0xFFFF) < 1024) {
      Serial.printf("OTA: %u/%u\n", (unsigned)s_received, (unsigned)s_length);
    }
  }

  if (s_received < s_length) {
    if (!s_client.connected()) {
      Serial.println("OTA: disconnected mid-transfer");
      Update.abort();
      resetRequest();
    }
    return;
  }

  if (!Update.end(true)) {
    Serial.printf("OTA: end failed error=%u\n", Update.getError());
    reply(500, "verify failed");
    resetRequest();
    return;
  }
  Serial.println("OTA: complete, rebooting");
  reply(200, "ok");
  s_uploading = false;
  s_inBody = false;
  delay(500);
  ESP.restart();
}
