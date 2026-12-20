#pragma once
#include <Arduino.h>
#include "Bus.h"
#include "Config.h"

#define HYDRA_DEFAULT_HOSTNAME "i2c-hydra-miner"

struct DeviceSettings {
  char ssid[33], wifi[65], account[33], miningKey[65], rigName[17];
  char alias[Bus::count][13];
  uint8_t diagnosticMode = 1; // First boot runs local jobs before pool setup.
  char poolHost[64];
  uint16_t poolPort;
  uint8_t slots, oled, enabled[Bus::count];
  uint8_t refreshSeconds = 5, legacyWpa = 0, manualIPv4 = 0;
  char ipv4[5][16]{}; // Address, subnet mask, gateway, DNS1 and DNS2.
  uint8_t alwaysAP = 0;
  char hostname[33] = HYDRA_DEFAULT_HOSTNAME;
  char apSSID[33] = "I2C Hydra Miner";
  char apKey[64]{};
  char apGateway[16] = "192.168.4.1";
  uint8_t apChannel = 6;
  uint8_t sdaPin = GPIO_SDA, sclPin = GPIO_SCL;
  uint8_t ledEnabled = 0; // Wi-Fi indicator is opt-in.
  bool active(uint8_t i) const { return i < slots && enabled[i]; }
};
extern DeviceSettings deviceSettings;
void loadSettings();
void loadFactoryDefaults(DeviceSettings &payloadData);
bool parseSlots(DeviceSettings &d, uint32_t count, uint32_t oled, const char *flags, const char *aliases);
bool saveSettings(const DeviceSettings &payloadData);
bool validName(const char *s);
bool validWifiPassword(const char *s);
bool networkValid(const DeviceSettings &d);
bool validSettings(const DeviceSettings &payloadData);
constexpr size_t rigNameCapacity = sizeof(DeviceSettings::rigName) + sizeof(DeviceSettings::alias[0]);
void makePoolName(uint8_t slotIndex, char (&workerName)[rigNameCapacity]);
