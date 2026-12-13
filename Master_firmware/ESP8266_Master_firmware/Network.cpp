#include <ESP8266WiFi.h>
#include "Config.h"
#include "Network.h"
#include <user_interface.h>
#include "DeviceSettings.h"

namespace {
constexpr uint32_t apDelayMs = 30000;
constexpr uint32_t stationRetryMs = 60000;
constexpr uint32_t apRetryMs = 5000;
uint32_t disconnectedSince, lastApAttempt, lastNotice, lastStationAttempt;
bool stationConfigured;
bool accessPointActive, apAttempt, wasConnected;
uint8_t reasonText, lastReason;
WiFiEventHandler disconnectHandler;
}

static bool configureStation() {
  if (deviceSettings.manualIPv4) {
    IPAddress address[5];
    for (unsigned i = 0; i < 5; ++i)
      if (*deviceSettings.ipv4[i] && !address[i].fromString(deviceSettings.ipv4[i])) return false;
    if (!*deviceSettings.ipv4[3]) address[3] = address[2];
    // Arduino argument order: local, DNS, gateway, subnet, secondary DNS.
    if (!WiFi.config(address[0], address[3], address[2], address[1], address[4])) return false;
  }
  // Prepare credentials, then apply the SDK threshold before association.
  WiFi.begin(deviceSettings.ssid, deviceSettings.wifi, 0, nullptr, false);
  station_config cfg{};
  if (!wifi_station_get_config(&cfg) ||
      strncmp(reinterpret_cast<const char *>(cfg.ssid), deviceSettings.ssid, sizeof(cfg.ssid)) ||
      strncmp(reinterpret_cast<const char *>(cfg.password), deviceSettings.wifi, sizeof(cfg.password))) return false;
  cfg.threshold.authmode = !*deviceSettings.wifi ? AUTH_OPEN : deviceSettings.legacyWpa ? AUTH_WPA_PSK : AUTH_WPA2_PSK;
#if NONOSDK >= 0x30200
  cfg.all_channel_scan = false; // Use fast scan with the configured authentication threshold.
#endif
  if (!wifi_station_set_config_current(&cfg)) return false;
  return wifi_station_connect();
}

void beginNetwork() {
  WiFi.persistent(false);
  WiFi.mode(WIFI_STA);
  WiFi.hostname(deviceSettings.hostname);
  disconnectedSince = lastStationAttempt = millis();
  WiFi.setAutoReconnect(false);
  if (*deviceSettings.ssid) {
    disconnectHandler = WiFi.onStationModeDisconnected([](const WiFiEventStationModeDisconnected &e) {
      reasonText = static_cast<uint8_t>(e.reason);
    });
    Serial.printf("Wi-Fi: connecting to %s\n", deviceSettings.ssid);
    stationConfigured = configureStation();
  } else {
    WiFi.disconnect(false);
  }
}

bool accessPointAvailable() { return accessPointActive; }
uint8_t wifiReasonCode() { return reasonText; }
const char *wifiReason() {
  switch (reasonText) {
    case 0: return "Connecting to the router";
    case 201: return "Network not found";
    case 202: return "Authentication failed";
    case 203: return "Association failed";
    case 15: case 204: return "Wi-Fi key negotiation timed out";
    default: return "Station disconnected";
  }
}

static bool startAccessPoint() {
  IPAddress gateway;
  if (!gateway.fromString(deviceSettings.apGateway) ||
      !WiFi.softAP(deviceSettings.apSSID, *deviceSettings.apKey ? deviceSettings.apKey : nullptr, deviceSettings.apChannel)) return false;

  // Place the DHCP range on the opposite half of the /24 from the gateway.
  IPAddress first = gateway, last = gateway;
  first[3] = gateway[3] < 128 ? 128 : 32;
  last[3] = first[3] + 63;
  ip_info info{};
  info.ip.addr = info.gw.addr = gateway.v4();
  info.netmask.addr = IPAddress(255, 255, 255, 0).v4();
  dhcps_lease lease{};
  lease.enable = true;
  lease.start_ip.addr = first.v4();
  lease.end_ip.addr = last.v4();
  wifi_softap_dhcps_stop();
  auto &dhcp = WiFi.softAPDhcpServer();
  if (!wifi_set_ip_info(SOFTAP_IF, &info) || !dhcp.set_dhcps_lease(&lease)) return false;
  dhcp.setRouter(true);
  return wifi_softap_dhcps_start();
}

static void maintainAccessPoint(uint32_t nowMs) {
  if (accessPointActive || (apAttempt && nowMs - lastApAttempt < apRetryMs)) return;
  apAttempt = true;
  lastApAttempt = nowMs;
  accessPointActive = startAccessPoint();
  if (accessPointActive) Serial.printf("Setup AP: %s | Dashboard: http://%s/\n", deviceSettings.apSSID, WiFi.softAPIP().toString().c_str());
  else {
    WiFi.enableAP(false);
    Serial.println(F("Could not start the setup AP. Retrying."));
  }
}

void serviceNetwork() {
  const uint32_t nowMs = millis();
  if (WiFi.status() == WL_CONNECTED) {
    if (deviceSettings.alwaysAP || !*deviceSettings.ssid) maintainAccessPoint(nowMs);
    else if (accessPointActive && (!apAttempt || nowMs - lastApAttempt >= apRetryMs)) {
      lastApAttempt = nowMs;
      if (WiFi.enableAP(false)) {
        accessPointActive = apAttempt = false;
        Serial.println(F("Setup AP off. Router connected."));
      }
    }
    wasConnected = true;
    reasonText = lastReason = 0;
    return;
  }
  if (wasConnected) {
    wasConnected = false;
    disconnectedSince = nowMs;
    lastStationAttempt = nowMs - stationRetryMs; // Try once immediately after losing an established link.
  }
  if (reasonText != lastReason || nowMs - lastNotice >= 10000) {
    Serial.printf("Wi-Fi: %s (status=%d, reason=%u)\n", wifiReason(), int(WiFi.status()), reasonText);
    lastReason = reasonText;
    lastNotice = nowMs;
  }
  if (!*deviceSettings.ssid || deviceSettings.alwaysAP || nowMs - disconnectedSince >= apDelayMs)
    maintainAccessPoint(nowMs);
  if (*deviceSettings.ssid && nowMs - lastStationAttempt >= stationRetryMs && WiFi.scanComplete() != WIFI_SCAN_RUNNING) {
    lastStationAttempt = nowMs;
    if (stationConfigured) WiFi.reconnect();
    else stationConfigured = configureStation();
  }
}
