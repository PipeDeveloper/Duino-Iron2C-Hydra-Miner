#pragma once
#include <Arduino.h>

namespace Oled {
struct Reading {
  uint8_t detected, enabled, samples;
  float total;
  int rssi;
  bool connected, apActive;
  uint8_t apClients;
  const char *stationSsid, *apSsid; // Persistent configuration strings.
  char local[16], ap[16];
};
bool due(uint32_t now);
void refresh(uint8_t address, uint32_t now, const Reading &reading, uint8_t intervalSeconds);
void service(uint32_t now);
bool online();
void stop();
}
