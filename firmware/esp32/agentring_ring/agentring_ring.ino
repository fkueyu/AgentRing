// AgentRing 固件：ESP32-C3 + WS2812B 灯环/灯条
//
// 只做一件事：拉取电脑上 AgentRing 服务的帧（默认 24 颗，NVS 可配 1–300 颗），
// 转成 GRB 推给灯环。颗数与形态（环/条）在配网门户或串口 `geometry` 里设置。
// 布局、配色、亮度、gamma 都在电脑侧计算（见 macos/AgentRingCore/Sources/AgentRingCore/FrameRenderer.swift），
// 所以换配色或动效不用重新烧录。
//
// Wi-Fi 不写死在代码里：
//   - 没有配置或连不上时，开一个临时热点 AgentRing-<ring_id>（开放），
//     手机连上后会自动弹出配网页（或手动打开 http://192.168.4.1/）。
//   - 配置保存在 NVS，重新烧录固件也不会丢。
//   - 串口 115200 也保留 wifi / wifi status / wifi clear / wifi portal /
//     pair / pair clear / reboot / info。
//
// 身份与配对（见 docs/pairing.zh.md）：
//   - ring_id 取 MAC 低 4 字节（8 位 hex），mDNS 主机名 agentring-<id>，
//     实例名与热点 SSID 都是 AgentRing-<id>。
//   - 未配对时蓝灯呼吸，每 5 s 敲一次同一子网里开了配对窗口的 Mac；
//     配对成功后白闪 3 次并转正常。
//   - 10 秒内连续上电 3 次清配对：方便灯环离线时也能被“忘记”。

#include <WiFi.h>
#include <Preferences.h>
#include <WebServer.h>
#include <DNSServer.h>

#include "config.h"
#include "geometry.h"
#include "identity.h"
#include "leds.h"
#include "portal_ui.h"
#include "ring_client.h"
#include "ota_server.h"


static uint32_t s_wifiDownSince = 0;  // 连续连不上 Wi-Fi 的起点；0 = 没在失败

static Preferences s_prefs;
static String s_ssid;
static String s_pass;

static const int SCAN_MAX = 16;
static String s_scanSsid[SCAN_MAX];
static int s_scanRssi[SCAN_MAX];
static int s_scanCount = 0;

static WebServer s_web(80);
static DNSServer s_dns;
static String s_apSsid;
static bool s_portal = false;
static bool s_webConfigured = false;
static uint32_t s_lastPortalFrame = 0;
static uint32_t s_lastStaRetry = 0;
static uint32_t s_appLostAt = 0;
static uint32_t s_lastLinkDraw = 0;
static bool s_linkOff = false;
static bool s_graceDark = false;  // 配对宽限期内已把灯环熄掉，避免每帧重发

// 主循环的灯效档位。只在档位切换时打一行日志，排查“灯环为什么是这个颜色”
// 时可以直接对照串口（Wi-Fi 配网/配对白闪等阻塞动画不在其中）。
enum LedMode : uint8_t { LED_BOOT, LED_FRAMES, LED_WAIT_PAIR, LED_GRACE, LED_CONNECTING, LED_LOST, LED_OFF };
static uint8_t s_ledMode = LED_BOOT;

static void noteLedMode(uint8_t mode) {
  if (mode == s_ledMode) return;
  s_ledMode = mode;
  static const char *const names[] = {"boot", "frames", "wait-pair", "pair-grace",
                                      "connecting", "lost-amber", "off"};
  Serial.printf("led: %s\n", names[mode]);
}

// MARK: - Wi-Fi 配置（NVS）

static void loadWifiConfig() {
  s_prefs.begin("agentring", false);
  s_ssid = s_prefs.getString("ssid", "");
  s_pass = s_prefs.getString("pass", "");
  if (s_ssid.isEmpty()) {
    String fallback = WIFI_SSID;
    // 忽略模板里的占位符，避免把 "YOUR_WIFI" 当成真 SSID 去连。
    if (fallback.length() && fallback != "YOUR_WIFI") {
      s_ssid = fallback;
      s_pass = WIFI_PASS;
    }
  }
}

static void saveWifiConfig(const String &ssid, const String &pass) {
  s_ssid = ssid;
  s_pass = pass;
  s_prefs.putString("ssid", ssid);
  s_prefs.putString("pass", pass);
}

static void clearWifiConfig() {
  s_ssid = "";
  s_pass = "";
  s_prefs.remove("ssid");
  s_prefs.remove("pass");
}

static void printWifiStatus() {
  Serial.printf("ssid: %s\n", s_ssid.length() ? s_ssid.c_str() : "(not configured)");
  if (WiFi.status() == WL_CONNECTED) {
    Serial.printf("ip: %s\n", WiFi.localIP().toString().c_str());
    Serial.printf("rssi: %d dBm\n", WiFi.RSSI());
    Serial.printf("mac: %s\n", WiFi.macAddress().c_str());
  } else {
    Serial.println("state: not connected");
  }
  if (s_portal) {
    Serial.printf("portal: %s  http://%s/\n", s_apSsid.c_str(), WiFi.softAPIP().toString().c_str());
  }
}

static bool connectWifi(bool keepAp = false) {
  if (!s_ssid.length()) {
    Serial.println("wifi: no credentials. Portal or serial 'wifi' can configure it.");
    return false;
  }
  WiFi.mode(keepAp ? WIFI_AP_STA : WIFI_STA);
  WiFi.setSleep(false);  // 关省电，帧率才稳
  WiFi.begin(s_ssid.c_str(), s_pass.c_str());
  Serial.printf("connecting to \"%s\"", s_ssid.c_str());
  uint32_t start = millis();
  uint32_t lastDot = 0;
  while (WiFi.status() != WL_CONNECTED && millis() - start < WIFI_CONNECT_TIMEOUT_MS) {
    // Two cyan dots patrol while the STA associates; the portal keeps its
    // purple identity when a retry runs in the background.
    if (s_portal) {
      showStatus(millis(), true);
    } else {
      showWifiConnecting(millis());
    }
    if (millis() - lastDot >= 200) {
      Serial.print('.');
      lastDot = millis();
    }
    delay(20);
  }
  bool ok = WiFi.status() == WL_CONNECTED;
  Serial.printf("\nWi-Fi %s ip=%s\n", ok ? "ok" : "failed", WiFi.localIP().toString().c_str());
  if (ok) {
    s_wifiDownSince = 0;
    if (!keepAp) showWifiConnected();
    ringEnsureMdns();
    otaBegin();
  }
  return ok;
}

// MARK: - 断电重置（10 秒内连续上电 3 次）

static uint8_t s_bootCount = 0;
static bool s_bootArmed = false;        // boot_count 还在“快速上电窗口”里
static uint32_t s_bootWindowStart = 0;

// setup() 里 +1：攒够 3 次就在还没连 Wi-Fi 前清配对并重启。
static void bootCountCheck() {
  s_bootCount = s_prefs.getUChar("boot_count", 0);
  s_bootCount = s_bootCount >= 255 ? 0 : (uint8_t)(s_bootCount + 1);
  if (s_bootCount >= BOOT_RESET_COUNT) {
    Serial.printf("boot: %u quick power cycles, clearing pairing and rebooting\n",
                  (unsigned)s_bootCount);
    ringPairClear();
    s_prefs.putUChar("boot_count", 0);
    delay(300);  // 让串口日志发出去
    ESP.restart();
    return;
  }
  s_prefs.putUChar("boot_count", s_bootCount);
  s_bootArmed = true;
  s_bootWindowStart = millis();
}

// loop() 里跑够 10 s 就清零，正常 OTA 重启（开机远早于 10 s）不会被误判。
static void bootCountExpire(uint32_t now) {
  if (!s_bootArmed) return;
  if ((uint32_t)(now - s_bootWindowStart) < BOOT_RESET_WINDOW_MS) return;
  s_bootArmed = false;
  s_prefs.putUChar("boot_count", 0);
}

// MARK: - 扫描与串口配置

static void scanWifi() {
  Serial.println("scanning 2.4GHz networks...");
  WiFi.mode(WIFI_STA);
  WiFi.disconnect();
  int found = WiFi.scanNetworks();
  s_scanCount = 0;
  for (int i = 0; i < found && i < SCAN_MAX; i++) {
    s_scanSsid[i] = WiFi.SSID(i);
    s_scanRssi[i] = WiFi.RSSI(i);
    s_scanCount = i + 1;
    Serial.printf("  %2d) %s  %d dBm%s\n", i + 1, s_scanSsid[i].c_str(), s_scanRssi[i],
                  WiFi.encryptionType(i) == WIFI_AUTH_OPEN ? "  (open)" : "");
  }
  if (found <= 0) Serial.println("  (none; check 2.4GHz and antenna)");
  WiFi.scanDelete();
}

static String readLine(uint32_t timeoutMs) {
  String line;
  uint32_t start = millis();
  while (millis() - start < timeoutMs) {
    while (Serial.available()) {
      char c = (char)Serial.read();
      if (c == '\r') continue;
      if (c == '\n') return line;
      if (c == '\b' || c == 0x7f) {
        if (line.length()) line.remove(line.length() - 1);
        continue;
      }
      if (line.length() < 128) line += c;
    }
    delay(10);
  }
  return line;
}

static bool serialConfig() {
  Serial.println();
  Serial.println("== Wi-Fi configuration ==");
  scanWifi();
  Serial.println("SSID (number or name, empty to cancel):");
  String ssid = readLine(120000);
  if (!ssid.length()) {
    Serial.println("cancelled");
    return false;
  }
  bool numeric = true;
  for (size_t i = 0; i < ssid.length(); i++) {
    if (!isDigit(ssid[i])) { numeric = false; break; }
  }
  if (numeric) {
    int index = ssid.toInt();
    if (index >= 1 && index <= s_scanCount) ssid = s_scanSsid[index - 1];
  }
  Serial.println("Password (empty for an open network):");
  String pass = readLine(120000);

  saveWifiConfig(ssid, pass);
  Serial.printf("saved \"%s\" to NVS\n", ssid.c_str());

  WiFi.disconnect(true);
  delay(200);
  if (connectWifi()) {
    ringReset();
    return true;
  }
  Serial.println("connect failed. Type 'wifi' to try again, or 'wifi portal'.");
  return false;
}

// MARK: - 配网热点（captive portal）

static void handlePortalRoot() {
  s_web.send(200, "text/html; charset=utf-8",
              portalPage(s_scanCount, s_scanSsid, s_scanRssi, s_apSsid, WiFi.softAPIP(),
                         geometryCount(), geometryIsStrip()));
}

static void stopPortal();

static void handlePortalSave() {
  String ssid = s_web.arg("manual");
  ssid.trim();
  if (!ssid.length()) ssid = s_web.arg("ssid");
  String pass = s_web.arg("password");

  if (!ssid.length()) {
    s_web.send(400, "text/html; charset=utf-8", resultPage(false, "请选择或输入 Wi-Fi 名称。"));
    return;
  }

  uint16_t pixels = (uint16_t)s_web.arg("pixels").toInt();
  if (pixels == 0) pixels = geometryCount();
  bool strip = s_web.arg("shape") == "strip";
  geometrySet(pixels, strip ? LED_SHAPE_STRIP : LED_SHAPE_RING, true);
  ringReset();

  saveWifiConfig(ssid, pass);
  bool ok = connectWifi(true);
  if (ok) {
    ringReset();
    String message = String("已连接 \"") + ssid + "\" · IP " + WiFi.localIP().toString();
    s_web.send(200, "text/html; charset=utf-8", resultPage(true, message));
    delay(300);
    stopPortal();
  } else {
    String message = String("连接 \"") + ssid + "\" 失败，请检查密码、信号，或换一个 2.4GHz 网络。";
    s_web.send(200, "text/html; charset=utf-8", resultPage(false, message));
  }
}

static void handlePortalNotFound() {
  s_web.sendHeader("Location", String("http://") + WiFi.softAPIP().toString() + "/", true);
  s_web.send(302, "text/plain", "");
}

static void startPortal() {
  if (s_portal) return;
  Serial.println("starting config portal...");
  showConfigMode(millis());
  scanWifi();

  // 所有环共用一个 SSID 会撞名，改用唯一 ring_id：AgentRing-65123456。
  s_apSsid = ringApSsid();

  WiFi.mode(WIFI_AP_STA);
  // Keep the setup AP off channel 1 by default: many 2.4 GHz routers use it,
  // and an AP inches from the ring otherwise jams its own station attempts.
  const uint8_t portalChannel = 6;
  bool ap = strlen(AP_PASSWORD)
                ? WiFi.softAP(s_apSsid.c_str(), AP_PASSWORD, portalChannel)
                : WiFi.softAP(s_apSsid.c_str(), nullptr, portalChannel);
  if (!ap) {
    Serial.println("softAP failed");
    return;
  }

  IPAddress ip = WiFi.softAPIP();
  s_dns.start(53, "*", ip);
  if (!s_webConfigured) {
    s_web.on("/", HTTP_GET, handlePortalRoot);
    s_web.on("/save", HTTP_POST, handlePortalSave);
    s_web.onNotFound(handlePortalNotFound);
    s_webConfigured = true;
  }
  s_web.begin();
  s_portal = true;
  s_lastPortalFrame = 0;
  s_lastStaRetry = millis();
  Serial.printf("AP: %s  ch%d  http://%s/\n", s_apSsid.c_str(), (int)portalChannel,
                ip.toString().c_str());
}

static void stopPortal() {
  if (!s_portal) return;
  s_web.stop();
  s_dns.stop();
  WiFi.softAPdisconnect(true);
  s_portal = false;
  WiFi.mode(WIFI_STA);
  ringEnsureMdns();
  s_wifiDownSince = 0;
  Serial.println("portal stopped");
}

// MARK: - 串口命令

static void handleSerialCommand(String line) {
  line.trim();
  if (!line.length()) return;
  String cmd = line;
  cmd.toLowerCase();

  if ((cmd == "wifi" || cmd == "wifi set") && s_portal) {
    Serial.printf("portal already active: join %s, open http://%s/\n", s_apSsid.c_str(),
                  WiFi.softAPIP().toString().c_str());
  } else if (cmd == "wifi" || cmd == "wifi set") {
    serialConfig();
  } else if (cmd == "wifi portal") {
    startPortal();
  } else if (cmd == "wifi status") {
    printWifiStatus();
  } else if (cmd == "wifi clear") {
    clearWifiConfig();
    WiFi.disconnect(true);
    ringStopMdns();
    Serial.println("wifi cleared. Type 'wifi' or 'wifi portal' to configure.");
  } else if (cmd == "pair" || cmd == "pair status") {
    Serial.printf("pair: %s\n", ringPaired() ? "paired" : "unpaired");
    Serial.printf("ring id: %s\n", ringId());
    Serial.printf("mDNS: %s.local / %s\n", ringMdnsHostname().c_str(),
                  ringMdnsInstance().c_str());
    if (ringPaired()) {
      Serial.printf("host: %s\n", ringPairHost());
    } else {
      Serial.println("host: (none; knocking every 5 s while a pair window is open)");
    }
  } else if (cmd == "pair clear") {
    ringPairClear();
    s_prefs.putUChar("boot_count", 0);
    Serial.println("pair: cleared, rebooting...");
    delay(200);
    ESP.restart();
  } else if (cmd == "info") {
    Serial.printf("fw: %s  ring id: %s\n", AGENTRING_FW_VERSION, ringId());
    Serial.printf("mDNS: %s.local / %s\n", ringMdnsHostname().c_str(),
                  ringMdnsInstance().c_str());
    Serial.printf("pair: %s\n", ringPaired() ? "paired" : "unpaired");
    if (ringPaired()) Serial.printf("pair host: %s\n", ringPairHost());
    Serial.printf("LED: GPIO%d x%u (%s), frame %dms\n", LED_GPIO, (unsigned)geometryCount(),
                  geometryShapeName(), FRAME_INTERVAL_MS);
    printWifiStatus();
  } else if (cmd == "geometry" || cmd.startsWith("geometry ")) {
    if (cmd == "geometry") {
      Serial.printf("geometry: %u x WS2812B (%s)\n", (unsigned)geometryCount(),
                    geometryShapeName());
      Serial.println("usage: geometry <1-300> <ring|strip>");
    } else {
      String rest = line.substring(String("geometry ").length());
      rest.trim();
      int space = rest.indexOf(' ');
      String countText = space < 0 ? rest : rest.substring(0, space);
      String shapeText = space < 0 ? "" : rest.substring(space + 1);
      shapeText.trim();
      shapeText.toLowerCase();
      int value = countText.toInt();
      if (value < 1 || value > LED_MAX_COUNT) {
        Serial.printf("invalid count; use 1-%d\n", LED_MAX_COUNT);
        return;
      }
      LedShape shape = geometryShape();
      if (shapeText == "strip") {
        shape = LED_SHAPE_STRIP;
      } else if (shapeText == "ring") {
        shape = LED_SHAPE_RING;
      } else if (shapeText.length()) {
        Serial.println("shape must be ring or strip");
        return;
      }
      geometrySet((uint16_t)value, shape, true);
      ringReset();
      Serial.printf("geometry: %u x WS2812B (%s)\n", (unsigned)geometryCount(),
                    geometryShapeName());
    }
  } else if (cmd == "reboot") {
    Serial.println("rebooting...");
    delay(100);
    ESP.restart();
  } else if (cmd == "help") {
    Serial.println(
        "commands: wifi | wifi portal | wifi status | wifi clear | geometry | pair | pair clear | "
        "info | reboot");
  } else {
    Serial.println("unknown command; type 'help'");
  }
}

static void pollSerial() {
  static String line;
  while (Serial.available()) {
    char c = (char)Serial.read();
    if (c == '\r') continue;
    if (c == '\n') {
      if (line.length()) handleSerialCommand(line);
      line = "";
    } else if (c == '\b' || c == 0x7f) {
      if (line.length()) line.remove(line.length() - 1);
    } else if (line.length() < 128) {
      line += c;
    }
  }
}

// MARK: - Arduino

void setup() {
  Serial.begin(115200);
  delay(200);
  geometryBegin();
  ledsBegin();
  showBootAnimation();

  identityBegin();
  Serial.println("\nAgentRing ring firmware");
  Serial.printf("fw: %s  ring id: %s\n", AGENTRING_FW_VERSION, ringId());
  Serial.printf("mDNS: %s.local (%s)\n", ringMdnsHostname().c_str(),
                ringMdnsInstance().c_str());
  Serial.printf("LED: GPIO%d x%u (%s), frame %dms\n", LED_GPIO, (unsigned)geometryCount(),
                geometryShapeName(), FRAME_INTERVAL_MS);
  Serial.println(
      "commands: wifi | wifi portal | wifi status | wifi clear | geometry | pair | pair clear | "
      "info | reboot");

  loadWifiConfig();
  ringBegin();       // 读 NVS 里的配对状态
  bootCountCheck();  // 10 s 内第 3 次上电会清配对并重启
  if (!connectWifi()) startPortal();
}

void loop() {
  uint32_t now = millis();
  bootCountExpire(now);
  pollSerial();

  if (s_portal) {
    s_dns.processNextRequest();
    s_web.handleClient();
    // 25fps is plenty for a breathing animation; don't burn CPU at ~300fps.
    if (now - s_lastPortalFrame >= FRAME_INTERVAL_MS) {
      s_lastPortalFrame = now;
      showConfigMode(now);
    }
    // A saved network may come back after a router reboot. Retry it in the
    // background so the AP can close itself, but never while a phone is on the
    // portal page (softAPgetStationNum > 0), which would block the page.
    if (s_ssid.length() && WiFi.softAPgetStationNum() == 0 &&
        now - s_lastStaRetry >= AGENTRING_PORTAL_STA_RETRY_MS) {
      s_lastStaRetry = now;
      if (connectWifi(true)) {
        stopPortal();
        return;
      }
    }
    delay(2);
    return;
  }

  if (WiFi.status() != WL_CONNECTED) {
    ringReset();
    ringStopMdns();
    s_appLostAt = 0;
    s_linkOff = false;
    if (!s_ssid.length()) {
      startPortal();
    } else if (!connectWifi()) {
      if (s_wifiDownSince == 0) s_wifiDownSince = now;
      // 路由器重启、漫游切换时断几十秒很常见；这时候切到配网热点只会让
      // 恢复更慢。连续失败两分钟才认为这张网真的不可用。
      if ((uint32_t)(now - s_wifiDownSince) >= AGENTRING_PORTAL_AFTER_MS) {
        s_wifiDownSince = 0;
        showConfigMode(millis());
        startPortal();
      }
    }
    return;
  }

  otaPoll();
  if (otaBusy()) return;

  ringPoll(now);
  // ringPoll 里的 pumpStream 会阻塞到下一帧的节奏（还有 mDNS 查询、配对握手）。
  // 回来时 now 可能已经早于刚写入的 s_lastFrameAt，拿旧 now 做无符号相减会把
  // “刚收到帧”算成巨大的年龄，误判断联并在帧上叠画橙色。灯效判断必须用
  // ringPoll 返回后的时间。
  now = millis();
  if (ringHasFreshFrame(now)) {
    s_appLostAt = 0;
    s_graceDark = false;
    s_lastLinkDraw = 0;
    s_linkOff = false;
    noteLedMode(LED_FRAMES);
    return;
  }

  // 未配对：蓝色呼吸等配对窗口（§8），不进入 30 s 熄灭逻辑。
  if (!ringPaired()) {
    s_appLostAt = 0;
    s_linkOff = false;
    noteLedMode(LED_WAIT_PAIR);
    if (now - s_lastLinkDraw >= FRAME_INTERVAL_MS) {
      s_lastLinkDraw = now;
      showPairingWait(now);
    }
    return;
  }

  // 配对成功后先安静几秒：白闪刚结束时灯环才刚开始重连，这时画断联
  // 橙色动画会让人以为配对没成功（见 config.h AGENTRING_PAIR_GRACE_MS）。
  uint32_t pairedAt = ringPairedAtMs();
  if (pairedAt != 0 && (uint32_t)(now - pairedAt) < AGENTRING_PAIR_GRACE_MS) {
    s_appLostAt = 0;
    noteLedMode(LED_GRACE);
    if (!s_graceDark) {
      s_graceDark = true;
      ledsOff();
    }
    return;
  }
  s_graceDark = false;

  if (s_appLostAt == 0) s_appLostAt = now;
  uint32_t lostFor = now - s_appLostAt;
  if (lostFor < APP_DISCONNECT_LED_MS) {
    if (now - s_lastLinkDraw >= FRAME_INTERVAL_MS) {
      s_lastLinkDraw = now;
      if (ringHasStreamed()) {
        // 已经建立过帧流：橙色彗星表示 App 断联。
        noteLedMode(LED_LOST);
        showLinkLost(now);
      } else {
        // 这次开机/Wi-Fi 重连后还没收到过一帧，只是在找 Mac（例如刚开机
        // 还在等 mDNS）。不要让“断联”的橙色出现，沿用配网时的青色连点。
        noteLedMode(LED_CONNECTING);
        showWifiConnecting(now);
      }
    }
  } else if (!s_linkOff) {
    // Stay dark after the 30 s warning, but keep trying to reconnect.
    s_linkOff = true;
    noteLedMode(LED_OFF);
    ledsOff();
  }
}
