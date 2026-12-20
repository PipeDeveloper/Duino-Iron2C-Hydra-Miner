#include <WiFi.h>
#include <WebServer.h>
#include <ESPmDNS.h>
#include "Panel.h"
#include "DeviceSettings.h"
#include "WebSettings.h"

namespace {
WebServer server(80);
bool listening, nameRegistered, lanUp;

void sendStatus() {
  String json;
  server.sendHeader("Cache-Control", "no-store");
  if (!json.reserve(1152)) {
    server.send(503, "application/json", "{\"error\":\"memory\"}"); return;
  }
  const bool allSlots = server.arg("settings") == "1";
  if (!buildPanelJson(json, allSlots, nullptr)) {
    server.send(503, "application/json", "{\"error\":\"memory\"}");
    return;
  }
  server.send(200, "application/json; charset=utf-8", json);
}
}

bool appendQuoted(String &out, const char *text) {
  if (!out.concat('"')) return false;
  for (const unsigned char *p = (const unsigned char *)text; *p; ++p) {
    if ((*p == '"' || *p == '\\') && !out.concat('\\')) return false;
    if (!out.concat(*p < 32 ? ' ' : char(*p))) return false;
  }
  return out.concat('"');
}

void initPanel() {
  registerWebSettings(server);
  server.on("/api/estado", HTTP_GET, sendStatus);
}

void servicePanel(bool stationUp, bool apUp) {
  serviceRestart();
  if (stationUp != lanUp) {
    lanUp = stationUp;
    if (lanUp) {
      Serial.printf("Dashboard IP: http://%s/\n", WiFi.localIP().toString().c_str());
      nameRegistered = MDNS.begin(deviceSettings.hostname);
      if (nameRegistered) {
        MDNS.addService("http", "tcp", 80);
        Serial.printf("Dashboard: http://%s.local/\n", deviceSettings.hostname);
      }
    } else if (nameRegistered) {
      MDNS.end();
      nameRegistered = false;
    }
  }
  if (stationUp || apUp) {
    if (!listening) { server.begin(); listening = true; }
    server.handleClient();
  } else if (listening) {
    server.stop();
    listening = false;
  }
}
