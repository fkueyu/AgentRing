#pragma once

#include <Arduino.h>

/// Start the LAN OTA HTTP server after the station is connected.
void otaBegin();

/// Service one pending OTA request. Non-blocking when idle.
void otaPoll();

/// True while an update is being received (used to skip LED frame polling).
bool otaBusy();
