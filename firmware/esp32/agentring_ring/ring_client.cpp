// ring_client.cpp — mDNS 发现、配对握手与持久帧流客户端。
//
// 服务端在 Mac 上（_agentring._tcp）：连接后灯环先发一行 UTF-8 hello
// （`\n` 结尾），随后是 pixels*3 字节 RGB 帧。v2 hello 带灯环 id 和状态
// （paired / unpaired / probe），Mac 回一行文本：
//   AGENTRING ok      → 校验通过，下一字节起就是帧
//   AGENTRING wait    → 配对窗口已开，保留连接等用户选
//   AGENTRING reject  → 拒绝，换下一个候选
//   AGENTRING revoke  → 配对已失效，清 NVS 后回到未配对
//   AGENTRING pair …  → 配对成功，存 NVS、回 paired、白闪、立即重连
// 行为细节见 docs/pairing.zh.md §4/§7/§8。

#include <Arduino.h>
#include <Preferences.h>
#include <WiFi.h>
#include <ESPmDNS.h>

#include "config.h"
#include "geometry.h"
#include "identity.h"
#include "leds.h"
#include "ring_client.h"

// NVS 键，和 Wi-Fi 配置共用 "agentring" 命名空间（§3）。
static const char *NVS_PAIR_HOST = "pair_host";
static const char *NVS_PAIR_SECRET = "pair_secret";

enum Phase : uint8_t {
  PHASE_DISCOVER = 0,   // 已配对：找 Mac / 连上握手
  PHASE_SCAN = 1,       // 未配对：扫候选 Mac 逐个敲门
  PHASE_STREAM = 2,     // 已握手：收帧
  PHASE_PAIR_WAIT = 3,  // 未配对：连接保留，等 pair/reject
};

enum HelloState : uint8_t {
  HELLO_PAIRED = 0,
  HELLO_UNPAIRED = 1,
  HELLO_PROBE = 2,
};

static WiFiClient s_stream;
static bool s_mdns = false;
static Phase s_phase = PHASE_DISCOVER;

static String s_pairHost;    // 非空 = 已配对
static String s_pairSecret;
static bool s_pairsLoaded = false;

static IPAddress s_targetIp;
static uint16_t s_targetPort = AGENTRING_STREAM_PORT;

static uint32_t s_pairedAtMs = 0;       // 最近一次配对成功的时间（millis）
static uint32_t s_nextActionAt = 0;     // 下一次发现/扫描/敲门的时间
static uint32_t s_pairDeadline = 0;     // PAIR_WAIT 总超时（200 s）
static uint32_t s_lastProbeAt = 0;      // 上次 probe 回退；0 = 还没试过
static bool s_lastQueryHadTxt = false;  // 上次 queryService 里有没有非空 TXT
static String s_pairLine;               // PAIR_WAIT 的半行缓冲

static int s_failures = 0;
static int s_discoverFailures = 0;  // 连续找不到/连不上 Mac 的次数，只用于退避
static int s_fetchErrors = 0;
static int s_connectErrors = 0;
static uint32_t s_lastShownAt = 0;
static uint32_t s_lastFrameAt = 0;
static int s_connects = 0;  // 进入流模式的次数，诊断重连频率用

// 未配对扫描时缓存的候选 Mac；每个 ringPoll 只敲一个，避免一次卡太久。
static IPAddress s_candidates[AGENTRING_PAIR_MAX_CANDIDATES];
static uint16_t s_candidatePorts[AGENTRING_PAIR_MAX_CANDIDATES];
static int s_candidateCount = 0;
static int s_candidateIndex = 0;

// millis() 回绕安全的“到点”判断：now 在 at 之后（含相等）为真。
static bool due(uint32_t now, uint32_t at) {
  return (int32_t)(now - at) >= 0;
}

// 断线后的重试节奏：1 s → 2 s → 4 s → 5 s 封顶。之前一律等 5 s，一次
// 十几秒的 Wi-Fi 抖动也要多等两轮才连回来；而持续失败时又不该刷屏。
static uint32_t retryDelay() {
  if (s_discoverFailures <= 0) return 1000;
  if (s_discoverFailures >= 3) return AGENTRING_DISCOVER_RETRY_MS;
  return 1000u << s_discoverFailures;
}

// MARK: - 配对状态（NVS）

static void clearPairing();

static void loadPairing() {
  if (s_pairsLoaded) return;
  s_pairsLoaded = true;
  Preferences prefs;
  if (prefs.begin("agentring", true)) {
    s_pairHost = prefs.getString(NVS_PAIR_HOST, "");
    s_pairSecret = prefs.getString(NVS_PAIR_SECRET, "");
    prefs.end();
  }
  s_pairHost.trim();
  s_pairSecret.trim();
  // 不完整的配对（只有 host 没有 32 位 secret）无法握手，直接当未配对。
  if (s_pairHost.length() && s_pairSecret.length() != 32) {
    Serial.println("pair: incomplete NVS record, clearing");
    clearPairing();
    Serial.println("pair: unpaired (will knock for a pairing window)");
    return;
  }
  if (s_pairHost.length()) {
    Serial.printf("pair: paired host=%s\n", s_pairHost.c_str());
  } else {
    Serial.println("pair: unpaired (will knock for a pairing window)");
  }
}

static void savePairing(const String &host, const String &secret) {
  s_pairHost = host;
  s_pairSecret = secret;
  Preferences prefs;
  if (prefs.begin("agentring", false)) {
    prefs.putString(NVS_PAIR_HOST, host);
    prefs.putString(NVS_PAIR_SECRET, secret);
    prefs.end();
  }
}

static void clearPairing() {
  s_pairHost = "";
  s_pairSecret = "";
  Preferences prefs;
  if (prefs.begin("agentring", false)) {
    prefs.remove(NVS_PAIR_HOST);
    prefs.remove(NVS_PAIR_SECRET);
    prefs.end();
  }
}

// MARK: - mDNS

static void advertiseMdns() {
  if (!s_mdns) return;
  char px[8];
  snprintf(px, sizeof(px), "%u", (unsigned)geometryCount());
  const char *st = s_pairHost.length() ? "paired" : "unpaired";
  MDNS.setInstanceName(ringMdnsInstance());
  if (!MDNS.addService("agentring", "tcp", AGENTRING_STREAM_PORT)) {
    Serial.println("mDNS: addService failed");
    return;
  }
  MDNS.addServiceTxt("agentring", "tcp", "id", ringId());
  MDNS.addServiceTxt("agentring", "tcp", "px", (const char *)px);
  MDNS.addServiceTxt("agentring", "tcp", "sh", geometryShapeName());
  MDNS.addServiceTxt("agentring", "tcp", "fw", AGENTRING_FW_VERSION);
  MDNS.addServiceTxt("agentring", "tcp", "st", st);
  Serial.printf("mDNS: %s.local (%s, st=%s)\n", ringMdnsHostname().c_str(),
                ringMdnsInstance().c_str(), st);
}

static uint32_t s_lastMdnsTry = 0;

static void ensureMdns() {
  if (s_mdns || WiFi.status() != WL_CONNECTED) return;
  // 失败时不要每个 loop 都重试（begin 内部会碰网络栈）。
  if (s_lastMdnsTry != 0 && (uint32_t)(millis() - s_lastMdnsTry) < 2000) return;
  s_lastMdnsTry = millis();
  if (!MDNS.begin(ringMdnsHostname().c_str())) {
    Serial.println("mDNS: begin failed");
    return;
  }
  s_mdns = true;
  advertiseMdns();
}

// 重新广播（end + begin），让 TXT 的 st 或 px/sh 跟上最新状态。
static void refreshMdns() {
  if (!s_mdns) return;
  MDNS.end();
  s_mdns = false;
  ensureMdns();
}

// MARK: - 地址与候选判定

// Mac 有多个网卡（Wi-Fi、bridge、Tailscale…），只认同我们 STA 同子网的 IPv4。
static bool validAddress(const IPAddress &a, uint16_t port) {
  if (port == 0) return false;
  if (a[0] == 0 || a[0] == 255) return false;
  if (a[0] == 169 && a[1] == 254) return false;  // link-local
  IPAddress local = WiFi.localIP();
  if (local[0] == 0) return false;
  return a[0] == local[0] && a[1] == local[1] && a[2] == local[2];
}

// 灯环广播的 TXT 带 px（灯珠数）；自己也在广播，要排除。
static bool isRingInstance(int i) {
  if (MDNS.txt(i, "px").length()) return true;
  String id = MDNS.txt(i, "id");
  return id.length() && id == ringId();
}

// v2 Mac 的 TXT 带 v=2；老 Mac 没有 TXT，靠 36 字符 UUID 兜底。
static bool isMacInstance(int i) {
  if (MDNS.txt(i, "v").length()) return true;
  if (isRingInstance(i)) return false;
  return MDNS.txt(i, "id").length() == 36;
}

// AGENTRING_HOST 编译期覆盖（调试用）：IP 直接解析，主机名走一次 DNS。
static bool staticHostAddress(IPAddress &out) {
  if (strlen(AGENTRING_HOST) == 0) return false;
  if (out.fromString(AGENTRING_HOST)) return true;
  return WiFi.hostByName(AGENTRING_HOST, out) == 1;
}

// MARK: - 行协议

// 读一行（\n 结尾）；最多 160 字节，超时返回已读到的内容。
static String readLine(uint32_t timeoutMs) {
  String line;
  uint32_t start = millis();
  while (millis() - start < timeoutMs) {
    while (s_stream.available()) {
      char c = (char)s_stream.read();
      if (c == '\n') {
        line.trim();
        return line;
      }
      if (c != '\r' && line.length() < 160) line += c;
    }
    if (!s_stream.connected()) break;
    delay(2);
  }
  line.trim();
  return line;
}

// 发 `AGENTRING hello 2 …`（§4.1），字段顺序和协议一致。
static void sendHello(HelloState state) {
  const char *name = state == HELLO_PAIRED ? "paired"
                     : (state == HELLO_UNPAIRED ? "unpaired" : "probe");
  String line = String("AGENTRING hello 2 id=") + ringId() + " pixels=" +
                String((unsigned)geometryCount()) + " shape=" + geometryShapeName() +
                " fw=" AGENTRING_FW_VERSION " state=" + name;
  if (state == HELLO_PAIRED) line += String(" secret=") + s_pairSecret;
  line += "\n";
  if (line.length() > 160) {  // 协议规定行上限 160 字节
    Serial.println("hello: line too long, abort");
    s_stream.stop();
    return;
  }
  s_stream.print(line);
  s_stream.flush();
  Serial.printf("hello: state=%s id=%s pixels=%u\n", name, ringId(),
                (unsigned)geometryCount());
}

// 取 "AGENTRING <verb> …" 里的 <verb>。
static String replyVerb(const String &line) {
  const char *prefix = "AGENTRING";
  if (!line.startsWith(prefix)) return "";
  int start = (int)strlen(prefix);
  int len = (int)line.length();
  while (start < len && line[start] == ' ') start++;
  int end = line.indexOf(' ', start);
  if (end < 0) end = len;
  return line.substring(start, end);
}

// 按空格分隔的 key=value 里取 value。
static String tokenValue(const String &line, const char *key) {
  String needle = String(" ") + key + "=";
  int at = line.indexOf(needle);
  if (at < 0) return "";
  int start = at + (int)needle.length();
  int end = line.indexOf(' ', start);
  if (end < 0) end = (int)line.length();
  return line.substring(start, end);
}

static bool isLowerHex(const String &s) {
  if (!s.length()) return false;
  for (size_t i = 0; i < s.length(); i++) {
    char c = s[i];
    if (!((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f'))) return false;
  }
  return true;
}

// 配对字段：host 是 UUID v4（宽松到 8–63 位字母数字/连字符），secret 是 32 位小写 hex。
static bool validPairFields(const String &host, const String &secret) {
  if (host.length() < 8 || host.length() > 63) return false;
  for (size_t i = 0; i < host.length(); i++) {
    char c = host[i];
    bool ok = (c >= '0' && c <= '9') || (c >= 'a' && c <= 'z') || c == '-';
    if (!ok) return false;
  }
  return secret.length() == 32 && isLowerHex(secret);
}

// MARK: - 连接

static bool connectTo(const IPAddress &ip, uint16_t port, uint32_t timeoutMs) {
  s_stream.stop();
  if (!s_stream.connect(ip, port, (int32_t)timeoutMs)) {
    if (s_connectErrors++ < 5) {
      Serial.printf("stream: connect %s:%u failed\n", ip.toString().c_str(), (unsigned)port);
    }
    return false;
  }
  s_connectErrors = 0;
  s_stream.setNoDelay(true);
  s_stream.setTimeout((int32_t)AGENTRING_HELLO_REPLY_TIMEOUT_MS);
  return true;
}

// MARK: - 配对成功处理

static void handlePairLine(const String &line) {
  String host = tokenValue(line, "host");
  String secret = tokenValue(line, "secret");
  if (!validPairFields(host, secret)) {
    Serial.printf("pair: invalid pair line (host %u chars, secret %u chars)\n",
                  (unsigned)host.length(), (unsigned)secret.length());
    s_stream.stop();
    return;
  }

  savePairing(host, secret);
  // 配对连接就是灯环发起的到 Mac 的连接：把对端地址记下来，白闪结束后
  // 直接走“缓存地址重连”，不必再等一轮 mDNS 查询（§4.4）。
  IPAddress peer = s_stream.remoteIP();
  if (validAddress(peer, AGENTRING_STREAM_PORT)) {
    s_targetIp = peer;
    s_targetPort = AGENTRING_STREAM_PORT;
  }
  s_stream.print("AGENTRING paired\n");
  s_stream.flush();
  delay(100);  // 让确认行（Mac 等 8 s）先落到对端再断开
  s_stream.stop();
  Serial.printf("pair: saved host=%s\n", host.c_str());

  // 立即重走“已配对”流程（宏 §4.4）；白闪 3 次是配对成功动画（§8）。
  s_phase = PHASE_DISCOVER;
  s_nextActionAt = 0;
  s_failures = 0;
  s_discoverFailures = 0;
  s_fetchErrors = 0;
  s_lastShownAt = 0;
  s_lastFrameAt = 0;  // 新配对先算“还没建立过帧流”，重连期间不画断联橙色
  s_pairLine = "";
  refreshMdns();  // TXT st=paired
  showPairingDone();
  s_pairedAtMs = millis();
}

// 前向声明：pollPaired 在帧流函数之前。
static void pumpStream(uint32_t now);

// MARK: - 已配对流程

// 在 mDNS 结果里找 TXT id == pair_host 的同子网 Mac。
static bool findPairedTarget() {
  if (staticHostAddress(s_targetIp)) {
    s_targetPort = AGENTRING_STREAM_PORT;
    return true;
  }

  int found = MDNS.queryService("agentring", "tcp");
  if (found <= 0) {
    s_lastQueryHadTxt = false;
    return false;
  }
  s_lastQueryHadTxt = false;
  for (int i = 0; i < found; i++) {
    if (MDNS.numTxt(i) > 0) {
      s_lastQueryHadTxt = true;
      break;
    }
  }
  for (int i = 0; i < found; i++) {
    if (MDNS.txt(i, "id") != s_pairHost) continue;
    IPAddress a = MDNS.address(i);
    uint16_t port = MDNS.port(i);
    if (!validAddress(a, port)) continue;
    s_targetIp = a;
    s_targetPort = port;
    return true;
  }
  return false;
}

// 老 Mac（或库拿不到 TXT）时的回退：发 state=probe 的 hello，回 ok 的 IP 即 owner。
static bool probeForOwner() {
  int found = MDNS.queryService("agentring", "tcp");
  if (found <= 0) return false;

  for (int i = 0; i < found; i++) {
    // 只探“没有任何 TXT”的旧版 Mac；v2 Mac 一定有 id，走正常路径。
    if (MDNS.numTxt(i) > 0) continue;
    IPAddress a = MDNS.address(i);
    uint16_t port = MDNS.port(i);
    if (!validAddress(a, port)) continue;

    Serial.printf("probe: ask %s:%u\n", a.toString().c_str(), (unsigned)port);
    if (!connectTo(a, port, AGENTRING_PAIR_CONNECT_TIMEOUT_MS)) continue;
    sendHello(HELLO_PROBE);
    String reply = readLine(AGENTRING_HELLO_REPLY_TIMEOUT_MS);
    s_stream.stop();
    if (replyVerb(reply) != "ok") continue;

    Serial.printf("probe: owner is %s, reconnect as paired\n", a.toString().c_str());
    if (!connectTo(a, port, AGENTRING_PAIR_CONNECT_TIMEOUT_MS)) return false;
    sendHello(HELLO_PAIRED);
    reply = readLine(AGENTRING_HELLO_REPLY_TIMEOUT_MS);
    if (replyVerb(reply) == "ok") {
      s_targetIp = a;
      s_targetPort = port;
      s_phase = PHASE_STREAM;
      s_connects++;
      s_discoverFailures = 0;
      s_failures = 0;
      s_fetchErrors = 0;
      return true;
    }
    s_stream.stop();
    return false;
  }
  return false;
}

// 上次连上的 Mac 优先：先 probe（不带 secret）确认对方还是 owner，再按
// paired 重连。办公室/商用的 AP 常把组播过滤掉，丢线后 mDNS 要很久才回
// 应；这条快路径能把恢复压到百毫秒级。Mac 换 IP 时 probe 失败，回退 mDNS。
static bool tryCachedTarget() {
  if (s_targetIp[0] == 0) return false;
  uint16_t port = s_targetPort ? s_targetPort : AGENTRING_STREAM_PORT;
  if (!validAddress(s_targetIp, port)) return false;

  IPAddress ip = s_targetIp;
  if (!connectTo(ip, port, AGENTRING_PAIR_CONNECT_TIMEOUT_MS)) return false;
  sendHello(HELLO_PROBE);
  String reply = readLine(AGENTRING_HELLO_REPLY_TIMEOUT_MS);
  s_stream.stop();
  if (replyVerb(reply) != "ok") return false;

  if (!connectTo(ip, port, AGENTRING_PAIR_CONNECT_TIMEOUT_MS)) return false;
  sendHello(HELLO_PAIRED);
  reply = readLine(AGENTRING_HELLO_REPLY_TIMEOUT_MS);
  if (replyVerb(reply) != "ok") {
    s_stream.stop();
    return false;
  }
  s_targetIp = ip;
  s_targetPort = port;
  s_phase = PHASE_STREAM;
  s_connects++;
  s_discoverFailures = 0;
  s_fetchErrors = 0;
  Serial.printf("stream: paired (cached) %s:%u\n", ip.toString().c_str(), (unsigned)port);
  return true;
}

static void pollPaired(uint32_t now) {
  if (s_phase == PHASE_STREAM) {
    if (!s_stream.connected()) {
      s_stream.stop();
      s_phase = PHASE_DISCOVER;
      s_nextActionAt = now + 1000;
      return;
    }
    pumpStream(now);
    return;
  }

  if (s_phase != PHASE_DISCOVER) {
    s_phase = PHASE_DISCOVER;
    s_nextActionAt = now;
  }
  if (!due(now, s_nextActionAt)) return;

  if (tryCachedTarget()) return;

  if (findPairedTarget()) {
    if (!connectTo(s_targetIp, s_targetPort, AGENTRING_PAIR_CONNECT_TIMEOUT_MS)) {
      s_discoverFailures++;
      s_nextActionAt = now + retryDelay();
      return;
    }
    sendHello(HELLO_PAIRED);
    String reply = readLine(AGENTRING_HELLO_REPLY_TIMEOUT_MS);
    String verb = replyVerb(reply);
    if (verb == "ok") {
      s_phase = PHASE_STREAM;
      s_connects++;
      s_discoverFailures = 0;
      s_failures = 0;
      s_fetchErrors = 0;
      Serial.printf("stream: paired %s:%u (%u x %s)\n", s_targetIp.toString().c_str(),
                    (unsigned)s_targetPort, (unsigned)geometryCount(), geometryShapeName());
      return;
    }
    s_stream.stop();
    // 协议 §4.2 是 `AGENTRING revoke`；容忍写成 `revoked` 的实现更容易互通。
    if (verb == "revoke" || verb == "revoked") {
      Serial.println("pair: revoked by Mac, clearing pairing");
      ringPairClear();
      return;
    }
    s_discoverFailures++;
    s_nextActionAt = now + retryDelay();
    return;
  }

  // 找不到 pair_host 的 TXT：TXT 全空时回退 probe，10 s 最多一次。
  bool probeDue =
      s_lastProbeAt == 0 || (uint32_t)(now - s_lastProbeAt) >= AGENTRING_PROBE_INTERVAL_MS;
  if (!s_lastQueryHadTxt && probeDue) {
    s_lastProbeAt = now;
    if (probeForOwner()) {
      s_discoverFailures = 0;
      return;
    }
  }
  s_discoverFailures++;
  s_nextActionAt = now + retryDelay();
}

// MARK: - 未配对流程

// 扫一次候选 Mac，按“同子网 + 是 Mac + 去重”过滤，最多 8 个。
static void fillCandidates() {
  s_candidateCount = 0;
  s_candidateIndex = 0;

  // 调试覆盖：跳过 mDNS，只敲 AGENTRING_HOST。
  IPAddress forced;
  if (staticHostAddress(forced)) {
    s_candidates[0] = forced;
    s_candidatePorts[0] = AGENTRING_STREAM_PORT;
    s_candidateCount = 1;
    return;
  }

  int found = MDNS.queryService("agentring", "tcp");
  if (found <= 0) return;
  for (int i = 0; i < found && s_candidateCount < AGENTRING_PAIR_MAX_CANDIDATES; i++) {
    if (!isMacInstance(i)) continue;
    IPAddress a = MDNS.address(i);
    uint16_t port = MDNS.port(i);
    if (!validAddress(a, port)) continue;
    bool dup = false;
    for (int j = 0; j < s_candidateCount; j++) {
      if (s_candidates[j] == a) {
        dup = true;
        break;
      }
    }
    if (dup) continue;
    s_candidates[s_candidateCount] = a;
    s_candidatePorts[s_candidateCount] = port;
    s_candidateCount++;
  }
  if (s_candidateCount > 0) {
    Serial.printf("pair: %d candidate Mac(s)\n", s_candidateCount);
  }
}

// 敲一个候选：连上发 unpaired hello，按回复决定 wait / pair / 下一个。
static void knock(const IPAddress &ip, uint16_t port) {
  Serial.printf("pair: knock %s:%u\n", ip.toString().c_str(), (unsigned)port);
  if (!connectTo(ip, port, AGENTRING_PAIR_CONNECT_TIMEOUT_MS)) return;
  sendHello(HELLO_UNPAIRED);
  String reply = readLine(AGENTRING_HELLO_REPLY_TIMEOUT_MS);
  String verb = replyVerb(reply);

  if (verb == "wait") {
    // 配对窗口已开：保留连接等用户选，最多 200 s。
    s_phase = PHASE_PAIR_WAIT;
    s_pairLine = "";
    s_pairDeadline = millis() + AGENTRING_PAIR_WAIT_TIMEOUT_MS;
    Serial.println("pair: wait (window open), holding connection");
    return;
  }
  if (verb == "pair") {
    handlePairLine(reply);
    return;
  }
  // reject / 超时 / 其他行：换下一个候选，不改配对状态。
  s_stream.stop();
}

// PAIR_WAIT 期间非阻塞读行，让 loop() 继续跑动画和串口。
static void pollPairWait(uint32_t now) {
  if (!s_stream.connected()) {
    Serial.println("pair: connection closed while waiting");
    s_stream.stop();
    s_phase = PHASE_SCAN;
    s_candidateCount = 0;
    s_candidateIndex = 0;
    s_nextActionAt = now + AGENTRING_PAIR_KNOCK_INTERVAL_MS;
    return;
  }

  while (s_stream.available()) {
    char c = (char)s_stream.read();
    if (c == '\n') {
      String line = s_pairLine;
      s_pairLine = "";
      line.trim();
      String verb = replyVerb(line);
      if (verb == "pair") {
        handlePairLine(line);
        return;
      }
      if (verb == "reject") {
        Serial.println("pair: rejected, next candidate");
        s_stream.stop();
        s_phase = PHASE_SCAN;
        s_nextActionAt = now;
        return;
      }
      // 其他行忽略（Mac 可能夹带日志行）。
    } else if (c != '\r' && s_pairLine.length() < 160) {
      s_pairLine += c;
    }
  }

  if (due(now, s_pairDeadline)) {
    Serial.println("pair: wait timeout, rescanning");
    s_stream.stop();
    s_phase = PHASE_SCAN;
    s_candidateCount = 0;
    s_candidateIndex = 0;
    s_nextActionAt = now + AGENTRING_PAIR_KNOCK_INTERVAL_MS;
  }
}

static void pollUnpaired(uint32_t now) {
  if (s_phase == PHASE_PAIR_WAIT) {
    pollPairWait(now);
    return;
  }
  if (s_phase != PHASE_SCAN) {
    s_phase = PHASE_SCAN;
    s_candidateCount = 0;
    s_candidateIndex = 0;
    s_nextActionAt = now;
  }

  if (s_candidateCount == 0) {
    if (!due(now, s_nextActionAt)) return;
    fillCandidates();
    if (s_candidateCount == 0) {
      // 本子网还没有候选 Mac：5 s 后再扫。
      s_nextActionAt = now + AGENTRING_PAIR_KNOCK_INTERVAL_MS;
      return;
    }
  }

  if (s_candidateIndex >= s_candidateCount) {
    s_candidateCount = 0;
    s_candidateIndex = 0;
    s_nextActionAt = now + AGENTRING_PAIR_KNOCK_INTERVAL_MS;
    return;
  }

  IPAddress ip = s_candidates[s_candidateIndex];
  uint16_t port = s_candidatePorts[s_candidateIndex];
  s_candidateIndex++;
  knock(ip, port);
}

// MARK: - 帧流

static bool fetchFrame(uint8_t *out, size_t expected) {
  uint32_t start = millis();
  size_t got = 0;
  while (got < expected && millis() - start < STREAM_READ_TIMEOUT_MS) {
    int n = s_stream.read(out + got, expected - got);
    if (n > 0) {
      got += n;
    } else if (!s_stream.connected()) {
      break;
    } else {
      delay(1);
    }
  }

  if (got == expected) {
    s_fetchErrors = 0;
    // 网络可能在渲染期间送来一小段突发；只保留最新的完整帧，避免回放旧帧。
    while (s_stream.available() >= (int)expected) {
      uint8_t newer[LED_MAX_COUNT * 3];
      if (s_stream.read(newer, expected) != (int)expected) break;
      memcpy(out, newer, expected);
    }
    return true;
  }

  if (s_fetchErrors++ < 5) {
    Serial.printf("frame: stream short read %u/%u\n", (unsigned)got, (unsigned)expected);
  }
  return false;
}

static void pumpStream(uint32_t now) {
  static uint8_t frame[LED_MAX_COUNT * 3];
  size_t expected = (size_t)geometryCount() * 3;
  if (fetchFrame(frame, expected)) {
    // 即使 TCP 突发比灯带刷新快，也按 ~30 fps 的节奏显示。
    if (s_lastShownAt != 0) {
      uint32_t elapsed = millis() - s_lastShownAt;
      if (elapsed < FRAME_INTERVAL_MS) delay(FRAME_INTERVAL_MS - elapsed);
    }
    s_failures = 0;
    ledsShow(frame);
    s_lastShownAt = millis();
    s_lastFrameAt = millis();
    return;
  }

  // 断掉的连接必须重新发现（连续 5 次失败才放弃，沿用旧阈值）。
  if (!s_stream.connected()) s_stream.stop();
  if (++s_failures >= OFFLINE_AFTER_FAILURES) {
    s_failures = 0;
    s_stream.stop();
    s_phase = PHASE_DISCOVER;
    s_discoverFailures = 0;
    s_nextActionAt = now + 1000;
    Serial.println("stream: lost, re-discovering");
  }
}

// MARK: - 对外 API

void ringBegin() {
  loadPairing();
  s_phase = s_pairHost.length() ? PHASE_DISCOVER : PHASE_SCAN;
  s_nextActionAt = 0;
}

bool ringHasFreshFrame(uint32_t now) {
  return s_lastFrameAt != 0 && now - s_lastFrameAt <= APP_LINK_FRESH_MS;
}

bool ringHasStreamed() {
  return s_lastFrameAt != 0;
}

void ringReset() {
  s_stream.stop();
  s_failures = 0;
  s_discoverFailures = 0;
  s_fetchErrors = 0;
  s_connectErrors = 0;
  s_lastShownAt = 0;
  s_lastFrameAt = 0;
  s_pairLine = "";
  s_pairDeadline = 0;
  s_candidateCount = 0;
  s_candidateIndex = 0;
  s_nextActionAt = 0;
  s_phase = s_pairHost.length() ? PHASE_DISCOVER : PHASE_SCAN;
  // 几何可能刚改过，mDNS TXT 的 px/sh 跟着刷新。
  refreshMdns();
}

void ringStopMdns() {
  if (s_mdns) {
    MDNS.end();
    s_mdns = false;
  }
}

void ringEnsureMdns() {
  ensureMdns();
}

void ringPoll(uint32_t now) {
  ensureMdns();
  // mDNS 没起来时按 IP 调试也不受影响（AGENTRING_HOST）；有缓存地址时
  // 已配对重连也不依赖 mDNS。
  if (!s_mdns && strlen(AGENTRING_HOST) == 0 && s_targetIp[0] == 0) return;
  if (s_pairHost.length()) {
    pollPaired(now);
  } else {
    pollUnpaired(now);
  }
}

bool ringPaired() {
  return s_pairHost.length() > 0;
}

const char *ringPairHost() {
  return s_pairHost.c_str();
}

uint32_t ringPairedAtMs() {
  return s_pairedAtMs;
}

void ringPairClear() {
  clearPairing();
  s_stream.stop();
  s_phase = PHASE_SCAN;
  s_candidateCount = 0;
  s_candidateIndex = 0;
  s_nextActionAt = 0;
  s_pairLine = "";
  s_pairDeadline = 0;
  s_failures = 0;
  s_pairedAtMs = 0;
  refreshMdns();  // TXT st=unpaired
  Serial.println("pair: cleared, back to unpaired");
}

// 诊断用：灯环视角的连接状态。App 侧 /health 只能看到 Mac 认为的连接，
// 看不到灯环到底有没有在收帧；这个接口把 `lastFrameAgeMs` 暴露出来。
String ringStatusJson() {
  uint32_t now = millis();
  uint32_t age = s_lastFrameAt == 0 ? 0 : now - s_lastFrameAt;
  const char *phase = "discover";
  if (s_phase == PHASE_SCAN) phase = "scan";
  else if (s_phase == PHASE_STREAM) phase = "stream";
  else if (s_phase == PHASE_PAIR_WAIT) phase = "pair-wait";
  String out = "{\"fw\":\"" AGENTRING_FW_VERSION "\"";
  out += ",\"paired\":";
  out += ringPaired() ? "true" : "false";
  out += ",\"phase\":\"";
  out += phase;
  out += "\",\"connected\":";
  out += (s_phase == PHASE_STREAM && s_stream.connected()) ? "true" : "false";
  out += ",\"lastFrameAgeMs\":";
  out += String(age);
  out += ",\"connects\":";
  out += String(s_connects);
  out += ",\"rssi\":";
  out += String(WiFi.RSSI());
  out += ",\"ip\":\"";
  out += WiFi.localIP().toString();
  out += "\",\"uptimeMs\":";
  out += String(now);
  out += ",\"host\":\"";
  out += s_pairHost;
  out += "\"}";
  return out;
}
