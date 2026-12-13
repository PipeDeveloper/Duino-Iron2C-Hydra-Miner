#pragma once
#include <Arduino.h>

void beginNetwork();
void serviceNetwork();
bool accessPointAvailable();
const char *wifiReason();
uint8_t wifiReasonCode();

