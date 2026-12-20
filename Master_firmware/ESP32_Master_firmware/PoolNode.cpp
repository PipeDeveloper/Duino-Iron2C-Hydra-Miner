#include <Arduino.h>
#include <HTTPClient.h>
#include <WiFiClientSecure.h>
#include "src/third_party/ArduinoJson/ArduinoJson-v7.4.3.h"
#include <time.h>
#include "PoolNode.h"
#include "DeviceSettings.h"
#include "PoolCA.h"

namespace {
char statusValue[100] = "Waiting for an available worker";
bool resolveHost(const char *host, IPAddress &ip) {
  return *host && (ip.fromString(host) || WiFi.hostByName(host, ip) == 1);
}
bool querySelector(IPAddress &ip, uint16_t &port) {
  if (time(nullptr) < 1700000000) {
    strlcpy(statusValue, "Waiting for NTP sync for HTTPS", sizeof(statusValue));
    return false;
  }
  WiFiClientSecure tls;
  tls.setCACert(PoolCA::roots);
  tls.setHandshakeTimeout(5);
  HTTPClient http;
  http.useHTTP10(true);
  http.setConnectTimeout(3500);
  http.setTimeout(5000);
  if (!http.begin(tls, "https://server.duinocoin.com/getPool")) {
    strlcpy(statusValue, "Could not start the HTTPS request", sizeof(statusValue)); return false;
  }
  const int code = http.GET();
  bool ok = false;
  if (code != HTTP_CODE_OK) {
    snprintf(statusValue, sizeof(statusValue), "Invalid pool selector response (HTTP %d)", code);
  } else {
    JsonDocument data;
    if (deserializeJson(data, http.getStream()) || !(data["success"] | false)) {
      strlcpy(statusValue, "The selector returned an invalid node", sizeof(statusValue));
    } else {
      const char *host = data["ip"] | "";
      const unsigned long portNumber = data["port"].as<unsigned long>();
      ok = portNumber && portNumber <= 65535 && resolveHost(host, ip);
      if (ok) port = uint16_t(portNumber);
      else strlcpy(statusValue, "Invalid node address or port", sizeof(statusValue));
    }
  }
  http.end();
  return ok;
}
}
const char *selectorStatus() { return statusValue; }
bool pickPool(IPAddress &ip, uint16_t &port) {
  if (*deviceSettings.poolHost) {
    port = deviceSettings.poolPort;
    if (port && resolveHost(deviceSettings.poolHost, ip)) return true;
    strlcpy(statusValue, "Could not resolve the manual node", sizeof(statusValue));
  } else if (querySelector(ip, port)) return true;
  Serial.println(statusValue);
  return false;
}
