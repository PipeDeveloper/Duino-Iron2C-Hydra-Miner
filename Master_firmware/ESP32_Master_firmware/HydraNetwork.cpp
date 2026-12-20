#include <WiFi.h>
#include "Config.h"
#include "HydraNetwork.h"
#include <atomic>
#include "DeviceSettings.h"

namespace {
constexpr uint32_t apDelayMs = 30000;
constexpr uint32_t stationRetryMs = 60000;
constexpr uint32_t apRetryMs = 5000;
uint32_t disconnectedSince, lastApAttempt, lastNotice, lastStationAttempt;
bool stationConfigured;
bool accessPointActive, apAttempt, wasConnected;
std::atomic<uint8_t> disconnectReason{0};
uint8_t lastReason;
}

static bool configureStation() {
  if (deviceSettings.manualIPv4) {
    IPAddress address[5];
    for (unsigned i = 0; i < 5; ++i)
      if (*deviceSettings.ipv4[i] && !address[i].fromString(deviceSettings.ipv4[i])) return false;
    if (!*deviceSettings.ipv4[3]) address[3] = address[2];
    if (!WiFi.config(address[0], address[2], address[1], address[3], address[4])) return false;
  }
  WiFi.setMinSecurity(!*deviceSettings.wifi ? WIFI_AUTH_OPEN :
                      deviceSettings.legacyWpa ? WIFI_AUTH_WPA_PSK : WIFI_AUTH_WPA2_PSK);
  const auto status = WiFi.begin(deviceSettings.ssid, *deviceSettings.wifi ? deviceSettings.wifi : nullptr);
  return status != WL_CONNECT_FAILED;
}

void beginNetwork() {
  WiFi.persistent(false);
  WiFi.setHostname(deviceSettings.hostname);
  WiFi.mode(WIFI_STA);
  disconnectedSince = lastStationAttempt = millis();
  WiFi.setAutoReconnect(false);
  if (*deviceSettings.ssid) {
    WiFi.onEvent([](WiFiEvent_t, WiFiEventInfo_t info) {
      disconnectReason.store(info.wifi_sta_disconnected.reason);
    }, ARDUINO_EVENT_WIFI_STA_DISCONNECTED);
    Serial.printf("Wi-Fi: connecting to %s\n", deviceSettings.ssid);
    stationConfigured = configureStation();
  } else {
    WiFi.disconnect(false);
  }
}

bool accessPointAvailable() { return accessPointActive; }
uint8_t wifiReasonCode() { return disconnectReason.load(); }
const char *wifiReason() {
  switch (wifiReasonCode()) {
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
  if (!gateway.fromString(deviceSettings.apGateway) || !WiFi.enableAP(true)) return false;
  IPAddress leaseStart = gateway;
  leaseStart[3] = gateway[3] < 128 ? 128 : 32;
  if (!WiFi.softAPConfig(gateway, gateway, IPAddress(255,255,255,0), leaseStart)) return false;
  return WiFi.softAP(deviceSettings.apSSID, *deviceSettings.apKey ? deviceSettings.apKey : nullptr,
                     deviceSettings.apChannel);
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
    disconnectReason.store(0);
    lastReason = 0;
    return;
  }
  if (wasConnected) {
    wasConnected = false;
    disconnectedSince = nowMs;
    lastStationAttempt = nowMs - stationRetryMs; // Try once immediately after losing an established link.
  }
  const uint8_t reasonText = wifiReasonCode();
  if (reasonText != lastReason || nowMs - lastNotice >= 10000) {
    Serial.printf("Wi-Fi: %s (status=%d, reason=%u)\n", wifiReason(), int(WiFi.status()), reasonText);
    lastReason = reasonText;
    lastNotice = nowMs;
  }
  if (!*deviceSettings.ssid || deviceSettings.alwaysAP || nowMs - disconnectedSince >= apDelayMs)
    maintainAccessPoint(nowMs);
  if (*deviceSettings.ssid && nowMs - lastStationAttempt >= stationRetryMs && WiFi.scanComplete() != WIFI_SCAN_RUNNING) {
    lastStationAttempt = nowMs;
    if (!stationConfigured || !WiFi.reconnect()) stationConfigured = configureStation();
  }
}
