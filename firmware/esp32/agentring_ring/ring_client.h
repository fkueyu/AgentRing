// ring_client.h — frame transport + pairing handshake for the LED ring.
//
// 连接流程见 docs/pairing.zh.md §4：先发一行 `AGENTRING hello 2 …`，读一行
// 回复（ok/wait/reject/revoke/pair），再进入 pixels*3 字节的 RGB 帧流。

#pragma once

#include <Arduino.h>

/// 读取 NVS 里的配对状态并进入已配对/未配对流程。setup() 里调用一次。
void ringBegin();

void ringReset();
void ringStopMdns();
void ringEnsureMdns();
void ringPoll(uint32_t now);
bool ringHasFreshFrame(uint32_t now);
/// 本次开机（或最近一次 Wi-Fi 重连）以来是否收到过至少一帧。
bool ringHasStreamed();

// ---- 配对状态（NVS 命名空间 "agentring"）----

/// pair_host 非空 = 已配对。
bool ringPaired();
/// 已配对 Mac 的 host_id；未配对时为空字符串。
const char *ringPairHost();
/// 最近一次配对成功的 millis 时间；0 = 本次上电还没配过对。
uint32_t ringPairedAtMs();
/// 清掉 NVS 配对、断开连接并回到未配对扫描；mDNS TXT 的 st 同步刷新。
void ringPairClear();

/// 诊断：灯环视角的连接状态 JSON（phase / lastFrameAgeMs / connects / rssi）。
String ringStatusJson();
