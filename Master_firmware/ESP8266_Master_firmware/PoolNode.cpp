#include <Arduino.h>
#include <ESP8266HTTPClient.h>
#include <WiFiClientSecureBearSSL.h>
#include <ArduinoJson.h>
#include <time.h>
#include "PoolNode.h"
#include "DeviceSettings.h"
#include "PoolCA.h"

namespace {
constexpr char selector[] = "server.duinocoin.com";
char statusValue[100] = "Waiting for an available worker";
bool resolveHost(const char *host, IPAddress &ip) {
  return *host && (ip.fromString(host) || WiFi.hostByName(host, ip) == 1);
}
bool querySelector(IPAddress &ip, uint16_t &port) {
  if (time(nullptr) < 1700000000) {
    strlcpy(statusValue, "Waiting for NTP sync for HTTPS", sizeof(statusValue));
    return false;
  }
  IPAddress selectorIP;
  if (WiFi.hostByName(selector, selectorIP) != 1) {
    strlcpy(statusValue, "Pool selector DNS lookup failed", sizeof(statusValue));
    return false;
  }
  // Confirmed MFLN allows a smaller input buffer without truncating records.
  const bool supportsFragments = BearSSL::WiFiClientSecure::probeMaxFragmentLength(selectorIP, 443, 4096);
  static PoolCA::TrustStore roots; // One request at a time. Keep the trust store off the stack.
  BearSSL::WiFiClientSecure tls;
  if (supportsFragments) tls.setBufferSizes(4096, 512);
  tls.setCertStore(&roots);
  HTTPClient http;
  http.useHTTP10(true);
  http.setTimeout(7000);
  if (!http.begin(tls, "https://server.duinocoin.com/getPool")) {
    strlcpy(statusValue, "Could not start the HTTPS request", sizeof(statusValue)); return false;
  }
  // Measure before the handshake. BearSSL frees its buffers on failure.
  const uint32_t heap = ESP.getFreeHeap();
#if defined(UMM_INFO)
  const uint32_t largestBlock = ESP.getMaxFreeBlockSize();
#endif
  const int code = http.GET();
  bool ok = false;
  if (code != HTTP_CODE_OK) {
    const int tlsError = tls.getLastSSLError();
    if (tlsError == -1000) {
#if defined(UMM_INFO)
      snprintf_P(statusValue, sizeof(statusValue), PSTR("Not enough RAM for TLS (-1000). Free %lu B, largest block %lu B"),
                 (unsigned long)heap, (unsigned long)largestBlock);
#else
      snprintf_P(statusValue, sizeof(statusValue), PSTR("Not enough RAM for TLS (-1000). Free %lu B"),
                 (unsigned long)heap);
#endif
    } else {
      snprintf_P(statusValue, sizeof(statusValue), PSTR("Invalid pool selector response (HTTP %d, TLS %d)"), code, tlsError);
    }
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
