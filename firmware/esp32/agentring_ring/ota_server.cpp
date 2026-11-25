// ota_server.cpp — a tiny LAN OTA endpoint for the ESP32-C3.
//
// The App sends a raw application image as POST /ota with
// X-AgentRing-Token and Content-Length. It is intentionally not a browser
// form: no multipart parsing, no 1 MB String in RAM. The OTA partition is
// selected by the Update library, so the running image stays intact until the
// transfer finishes.

#include <WiFi.h>
#include <Update.h>

#include "config.h"
#include "ota_server.h"

static WiFiServer s_server(AGENTRING_OTA_PORT);
static WiFiClient s_client;
static bool s_started = false;
static bool s_uploading = false;
static String s_headers;
static size_t s_length = 0;
static size_t s_received = 0;
static bool s_inBody = false;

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

static void reply(int code, const char *body) {
  if (!s_client.connected()) return;
  const char *reason = code == 200 ? "OK" : (code == 401 ? "Unauthorized" : "Error");
  s_client.print("HTTP/1.1 ");
  s_client.print(code);
  s_client.print(" ");
  s_client.print(reason);
  s_client.print("\r\nContent-Type: text/plain\r\nContent-Length: ");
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
    while (s_client.available() && s_headers.length() < 8192) {
      s_headers += (char)s_client.read();
    }
    int headerEnd = s_headers.indexOf("\r\n\r\n");
    if (headerEnd < 0) return;

    String head = s_headers.substring(0, headerEnd);
    String requestLine = head.substring(0, head.indexOf("\r\n"));
    if (requestLine.startsWith("GET /version")) {
      reply(200, AGENTRING_FW_VERSION);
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
