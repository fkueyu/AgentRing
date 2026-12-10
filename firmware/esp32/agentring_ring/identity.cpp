// identity.cpp — 从 eFuse MAC 派生灯环身份，拼出 mDNS 名字和配网 SSID。

#include <Arduino.h>

#include "config.h"
#include "identity.h"

static char s_ringId[9] = {0};
static String s_mdnsHostname;
static String s_mdnsInstance;
static String s_apSsid;

void identityBegin() {
  // 协议 §2 规定 ring_id = MAC 后 4 字节（OUI 末字节 + 3 字节序列号）的小写 hex。
  // ESP.getEfuseMac() 把 MAC 的 6 个字节放在返回值的低 6 字节里，mac[0] 是低字节；
  // 只有 mac[2..5] 含序列号。旧实现取低 32 位，等于 OUI + 序列号首字节，同一批
  // 芯片会算出同一个 id，Mac 端的配对记录就会互相覆盖。
  uint64_t chip = ESP.getEfuseMac();
  const uint8_t *mac = reinterpret_cast<const uint8_t *>(&chip);
  snprintf(s_ringId, sizeof(s_ringId), "%02x%02x%02x%02x", mac[2], mac[3], mac[4], mac[5]);

  s_mdnsHostname = String("agentring-") + s_ringId;
  s_mdnsInstance = String(AP_SSID_PREFIX) + "-" + s_ringId;
  // AP SSID 与 mDNS 实例名同值："AgentRing-" + 8 hex = 19 字符 ≤ 32。
  s_apSsid = s_mdnsInstance;

  Serial.printf("ring id: %s  mdns: %s.local  ap: %s\n", s_ringId, s_mdnsHostname.c_str(),
                s_apSsid.c_str());
}

const char *ringId() {
  return s_ringId;
}

const String &ringMdnsHostname() {
  return s_mdnsHostname;
}

const String &ringMdnsInstance() {
  return s_mdnsInstance;
}

const String &ringApSsid() {
  return s_apSsid;
}
