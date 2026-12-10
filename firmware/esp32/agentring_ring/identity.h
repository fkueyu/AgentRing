// identity.h — 灯环的稳定身份：ring_id、mDNS 主机名/实例名、配网 AP SSID。
//
// ring_id 取 MAC 后 4 字节（OUI 末字节 + 3 字节序列号）的小写 hex（8 位），
// 由 ESP.getEfuseMac() 的 mac[2..5] 格式化。同一局域网里可能有多个灯环，
// Mac 和 App 都靠这个 id 区分它们（docs/pairing.zh.md §2）。

#pragma once

#include <Arduino.h>

/// 计算一次身份字符串，之后各处直接读。
void identityBegin();

/// 8 位小写 hex，例如 "65123456"。
const char *ringId();

/// mDNS 主机名（不含 .local），例如 "agentring-65123456"。
const String &ringMdnsHostname();

/// mDNS 实例名，例如 "AgentRing-65123456"。
const String &ringMdnsInstance();

/// 配网 AP SSID，例如 "AgentRing-65123456"（总长 ≤ 32）。
const String &ringApSsid();
