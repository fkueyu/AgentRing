// identity.cpp — 从 eFuse MAC 派生灯环身份，拼出 mDNS 名字和配网 SSID。

#include <Arduino.h>

#include "config.h"
#include "identity.h"

static char s_ringId[9] = {0};
static String s_mdnsHostname;
static String s_mdnsInstance;
static String s_apSsid;

void identityBegin() {
  // 协议 §2 规定 ring_id = ESP.getEfuseMac() 低 32 位按 %08x 格式化（小写）。
  // 固定 8 位，高位不足时左侧补 0（例如 0x0000abcd）。
  uint32_t low = (uint32_t)ESP.getEfuseMac();
  snprintf(s_ringId, sizeof(s_ringId), "%08x", (unsigned)low);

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
