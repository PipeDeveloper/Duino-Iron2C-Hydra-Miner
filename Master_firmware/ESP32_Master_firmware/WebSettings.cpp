#include "WebSettings.h"
#include "Panel.h"
#include <WiFi.h>
#include "DeviceSettings.h"
#include "src/boards/BoardProfile.h"
#include "Oled.h"
#include <memory>
#include <new>
#include "Config.h"
#include "HydraConsole.h"
#include "HydraWeb.h"
#include "Master.h"
#include <Update.h>
#include <esp_ota_ops.h>
#include <esp_random.h>
#include <stdlib.h>

namespace {
WebServer *web;
bool restartPending;
uint32_t restartSince;
void scheduleRestart() { restartSince = millis(); restartPending = true; }
void sendFlashText(int httpStatus, PGM_P messageText) {
  web->send_P(httpStatus, PSTR("text/plain; charset=utf-8"), messageText);
}
bool allowSettingsChange() {
  if (web->header("X-Duco-Accion") != "panel") { sendFlashText(403, PSTR("Request denied.")); return false; }
  if (restartPending) { sendFlashText(409, PSTR("Restart in progress.")); return false; }
  return true;
}

template<size_t N> bool copyField(const String &s, char (&destination)[N]) {
  if (s.length() >= N || s.length() != strlen(s.c_str())) return false;
  memset(destination, 0, N);
  memcpy(destination, s.c_str(), s.length());
  return true;
}
bool decimal(const String &s, uint32_t &fieldValue) {
  if (!s.length()) return false;
  uint32_t n = 0;
  for (size_t i = 0; i < s.length(); ++i) {
    char c = s[i];
    if (c < '0' || c > '9' || n > (UINT32_MAX - uint32_t(c-'0'))/10) return false;
    n = n*10 + (c-'0');
  }
  fieldValue = n;
  return true;
}
const char *const ipNames[] = {"ip", "mask", "gateway", "dns1", "dns2"};

bool readNetwork(DeviceSettings &d) {
  if (!web->hasArg("ssid") || !copyField(web->arg("ssid"), d.ssid)) return false;
  if (web->hasArg("alwaysAP")) {
    const String flag = web->arg("alwaysAP");
    if (flag != "0" && flag != "1") return false;
    d.alwaysAP = flag == "1";
  }
  if (web->hasArg("apSSID")) {
    uint32_t channel;
    const String key = web->arg("apKey");
    if (!copyField(web->arg("apSSID"), d.apSSID) || !copyField(web->arg("apGateway"), d.apGateway) ||
        !decimal(web->arg("apChannel"), channel) || channel < 1 || channel > 11) return false;
    d.apChannel = channel;
    if (web->arg("apOpen") == "1") memset(d.apKey, 0, sizeof(d.apKey));
    else if ((key.length() && !copyField(key, d.apKey)) || !*d.apKey) return false;
  }
  if (!*d.ssid) {
    memset(d.wifi, 0, sizeof(d.wifi));
    d.manualIPv4 = 0;
    return networkValid(d);
  }
  const String password = web->arg("wifi");
  if (web->arg("abierta") == "1") memset(d.wifi, 0, sizeof(d.wifi));
  else {
    if (password.length() && !copyField(password, d.wifi)) return false;
    if (!*d.wifi || !validWifiPassword(d.wifi)) return false;
  }
  const String security = web->arg("security"), mode = web->arg("ipv4Mode");
  if ((security != "wpa2" && security != "legacy") || (mode != "dhcp" && mode != "manual")) return false;
  d.legacyWpa = security == "legacy";
  d.manualIPv4 = mode == "manual";
  if (d.manualIPv4) {
    for (unsigned i = 0; i < 5; ++i)
      if (!copyField(web->arg(ipNames[i]), d.ipv4[i])) return false;
  }
  return networkValid(d);
}
void saveAndRestart(const DeviceSettings &d) {
  if (!saveSettings(d)) { sendFlashText(503, PSTR("Could not save settings in NVS.")); return; }
  if (deviceSettings.oled != d.oled) Oled::stop();
  sendFlashText(200, PSTR("Settings saved. The controller will restart. Reopen the dashboard on the configured network."));
  scheduleRestart();
}
void saveForm(bool networkOnly) {
  if (!allowSettingsChange()) return;
  std::unique_ptr<DeviceSettings> draft(new (std::nothrow) DeviceSettings(deviceSettings));
  if (!draft) { sendFlashText(503, PSTR("Not enough memory.")); return; }
  DeviceSettings &d = *draft;
  const String section = web->arg("section");
  const bool full = section.isEmpty() && !networkOnly; // Original full-settings POST.
  if (networkOnly || full) {
    if (!readNetwork(d)) {
      sendFlashText(400, PSTR("Check the network names, passwords, AP channel and IPv4 settings.")); return;
    }
    if (networkOnly) { saveAndRestart(d); return; }
  }
  if (section == "general" || full) {
    // Older forms omit both pins. A pin update always supplies the full pair.
    if (web->hasArg("sdaPin") || web->hasArg("sclPin")) {
      uint32_t sda, scl;
      if (!decimal(web->arg("sdaPin"), sda) || !decimal(web->arg("sclPin"), scl) ||
          !validI2cPins(sda, scl)) {
        sendFlashText(400, PSTR("Select two different supported I²C pins.")); return;
      }
      d.sdaPin = static_cast<uint8_t>(sda);
      d.sclPin = static_cast<uint8_t>(scl);
    }
    // An older form has no LED field. Preserve its existing preference.
    if (web->hasArg("ledEnabled")) {
      const String value = web->arg("ledEnabled");
      if (value != "0" && value != "1") {
        sendFlashText(400, PSTR("Invalid LED setting.")); return;
      }
      d.ledEnabled = value == "1";
    }
    if (d.ledEnabled && !Board::ledUsable(d.sdaPin, d.sclPin)) {
      sendFlashText(400, PSTR("Disable the built-in LED or select different I²C pins.")); return;
    }
    if (((section == "general" || web->hasArg("hostname")) && !copyField(web->arg("hostname"), d.hostname)) ||
        !validSettings(d)) {
      sendFlashText(400, PSTR("Check the hostname.")); return;
    }
    if (!full) { saveAndRestart(d); return; }
  }
  if (section == "others" || full) {
    uint32_t interval, address;
    if (!decimal(web->arg("refreshSeconds"), interval) || interval < 1 || interval > 5 ||
        !decimal(web->arg("oled"), address) || (address && address != 60 && address != 61)) {
      sendFlashText(400, PSTR("Check the OLED address and refresh interval.")); return;
    }
    d.refreshSeconds = interval;
    d.oled = address;
    if (!full) { saveAndRestart(d); return; }
  }
  if (!full && section != "mining") { sendFlashText(400, PSTR("Invalid settings section.")); return; }
  if (web->hasArg("equipo") && (!copyField(web->arg("equipo"), d.rigName) || !validName(d.rigName))) {
    sendFlashText(400, PSTR("Check the rig name.")); return;
  }
  const String submittedMiningKey = web->arg("minera");
  if (!copyField(web->arg("cuenta"), d.account) || (!*d.account && web->arg("modo") != "local")) {
    sendFlashText(400, PSTR("Check your Duino-Coin account in Settings.")); return;
  }
  if (web->arg("sinMinera") == "1") copyField(String("None"), d.miningKey);
  else if (submittedMiningKey.length() && !copyField(submittedMiningKey, d.miningKey)) { sendFlashText(400, PSTR("Mining key is too long.")); return; }
  if (web->hasArg("modo")) {
    const String requestedMode = web->arg("modo");
    if (requestedMode != "pool" && requestedMode != "local") { sendFlashText(400, PSTR("Invalid operating mode.")); return; }
    d.diagnosticMode = requestedMode == "local";
  }
  if (web->hasArg("nodo")) {
    if (!copyField(web->arg("nodo"), d.poolHost)) { sendFlashText(400, PSTR("Node name is too long.")); return; }
    uint32_t poolPort = 0;
    if (*d.poolHost && (!decimal(web->arg("puerto"), poolPort) || !poolPort || poolPort > 65535)) {
      sendFlashText(400, PSTR("Enter a TCP port from 1 to 65535.")); return;
    }
    d.poolPort = poolPort;
  }
  uint32_t slots = 0;
  const String flags = web->arg("enabled"), names = web->arg("aliases");
  if (!decimal(web->arg("slots"), slots) ||
      flags.length() != strlen(flags.c_str()) || names.length() != strlen(names.c_str()) ||
      !parseSlots(d, slots, d.oled, flags.c_str(), names.c_str())) {
    sendFlashText(400, PSTR("Check worker count, aliases and OLED address.")); return;
  }
  if (!validSettings(d)) {
    sendFlashText(400, PSTR("Check names, unique aliases and Wi-Fi password length.")); return;
  }
  saveAndRestart(d);
}
bool scanPending;
uint32_t scanSince;
void startScan() {
  if (!allowSettingsChange()) return;
  if (!scanPending || WiFi.scanComplete() != WIFI_SCAN_RUNNING) {
    scanPending = WiFi.scanNetworks(true) != WIFI_SCAN_FAILED;
    scanSince = millis();
  }
  web->send(scanPending ? 202 : 503, "text/plain", scanPending ? "Scanning" : "Scan failed");
}
static const char *scanSecurity(uint8_t encryption) {
  switch (encryption) {
    case WIFI_AUTH_OPEN: return "Open";
    case WIFI_AUTH_WEP: return "WEP";
    case WIFI_AUTH_WPA_PSK: return "WPA-PSK";
    case WIFI_AUTH_WPA2_PSK: return "WPA2-PSK";
    case WIFI_AUTH_WPA_WPA2_PSK: return "WPA/WPA2-PSK";
    case WIFI_AUTH_WPA3_PSK: return "WPA3-PSK";
    case WIFI_AUTH_WPA2_WPA3_PSK: return "WPA2/WPA3-PSK";
    case WIFI_AUTH_WPA2_ENTERPRISE: return "WPA2-Enterprise";
    default:            return "Unknown";
  }
}
void readScan() {
  web->sendHeader("Cache-Control", "no-store");
  int count = WiFi.scanComplete();
  if (!scanPending || count == WIFI_SCAN_FAILED) { sendFlashText(503, PSTR("Scan failed")); return; }
  if (count == WIFI_SCAN_RUNNING) { web->send(202, "application/json", "[]"); return; }
  String out;
  if (!out.reserve(1536) || !out.concat('[')) { sendFlashText(503, PSTR("Not enough memory.")); return; }
  unsigned added = 0;
  for (int i = 0; i < count && added < 20; ++i) {
    String ssid = WiFi.SSID(i);
    if (ssid.isEmpty()) continue;
    if ((added && !out.concat(',')) || !out.concat('[') || !appendQuoted(out, ssid.c_str()) ||
        !out.concat(',') || !out.concat(WiFi.RSSI(i)) || !out.concat(',') ||
        !appendQuoted(out, scanSecurity(WiFi.encryptionType(i))) || !out.concat(']')) {
      sendFlashText(503, PSTR("Not enough memory.")); return;
    }
    ++added;
  }
  if (!out.concat(']')) { sendFlashText(503, PSTR("Not enough memory.")); return; }
  web->send(200, "application/json", out);
}
void serveConsoleJson() {
  uint32_t since = 0, sessionId = 0;
  decimal(web->arg("desde"), since);
  decimal(web->arg("sesion"), sessionId);
  String out;
  web->sendHeader("Cache-Control", "no-store");
  if (!readConsole(out, since, sessionId)) { sendFlashText(503, PSTR("Not enough memory.")); return; }
  web->send(200, "application/json", out);
}

enum class UploadPhase { Inactive, Prepared, Writing, Received, Failed };
struct FirmwareUpload {
  UploadPhase statusValue = UploadPhase::Inactive;
  uint32_t bytes = 0, receivedBytes = 0, crc = UINT32_MAX, expectedCrc = 0, lastActivity = 0;
  uint8_t lastByteWritten = 0, imageChip[2]{};
  bool partStarted = false;
  char token[17]{};
  PGM_P error = nullptr;
} uploadState;
void cancelUpload(PGM_P error) {
  if (Update.isRunning()) Update.abort();
  uploadState.statusValue = UploadPhase::Failed;
  uploadState.error = error;
}
void prepareUpload() {
  if (!allowSettingsChange()) return;
  uint32_t bytes;
  String crc = web->arg("crc");
  const esp_partition_t *slot = esp_ota_get_next_update_partition(nullptr);
  if (!slot || !decimal(web->arg("bytes"), bytes) || bytes < 24 || bytes > slot->size ||
      crc.length() != 8 || strspn(crc.c_str(), "0123456789abcdefABCDEF") != 8) {
    sendFlashText(400, PSTR("Invalid image or insufficient OTA space.")); return;
  }
  cancelUpload(nullptr);
  uploadState = FirmwareUpload{};
  uploadState.statusValue = UploadPhase::Prepared;
  uploadState.lastActivity = millis(); uploadState.bytes = bytes; uploadState.expectedCrc = strtoul(crc.c_str(), nullptr, 16);
  snprintf(uploadState.token, sizeof(uploadState.token), "%08lx%08lx", (unsigned long)esp_random(), (unsigned long)esp_random());
  web->send(200, "text/plain", uploadState.token);
}
bool validUploadToken() { return uploadState.token[0] && web->header("X-Duco-Carga") == uploadState.token; }
void receiveUpload() {
  HTTPUpload &u = web->upload();
  if (u.status == UPLOAD_FILE_START) uploadState.partStarted = false;
  if (!validUploadToken()) return;
  uploadState.lastActivity = millis();
  if (u.status == UPLOAD_FILE_START) {
    if (restartPending || web->header("X-Duco-Accion") != "panel") return;
    if (uploadState.statusValue != UploadPhase::Prepared || u.name != "firmware" || !u.filename.endsWith(".bin")) {
      cancelUpload(PSTR("Select one .bin firmware file.")); return;
    }
    if (!Update.begin(uploadState.bytes, U_FLASH)) { cancelUpload(PSTR("Insufficient space or memory for OTA.")); return; }
    uploadState.partStarted = true;
    uploadState.statusValue = UploadPhase::Writing;
    return;
  }
  if (!uploadState.partStarted || uploadState.statusValue != UploadPhase::Writing) return;
  if (u.status == UPLOAD_FILE_ABORTED) { cancelUpload(PSTR("Transfer interrupted.")); return; }
  if (u.status == UPLOAD_FILE_END) {
    if (uploadState.receivedBytes != uploadState.bytes || (uploadState.crc ^ UINT32_MAX) != uploadState.expectedCrc)
      cancelUpload(PSTR("Image length or CRC32 mismatch."));
    else uploadState.statusValue = UploadPhase::Received;
    return;
  }
  if (u.status != UPLOAD_FILE_WRITE || !u.currentSize) return;
  uint8_t *p = u.buf;
  const size_t n = u.currentSize;
  if (n > uploadState.bytes - uploadState.receivedBytes || (!uploadState.receivedBytes && p[0] != 0xe9)) {
    cancelUpload(PSTR("Unexpected firmware format or size.")); return;
  }
  // esp_image_header_t stores the little-endian chip ID at offsets 12 and 13.
  // Multipart writes may split these bytes across adjacent chunks.
  for (size_t offset = 12; offset <= 13; ++offset) {
    if (offset >= uploadState.receivedBytes && offset - uploadState.receivedBytes < n)
      uploadState.imageChip[offset - 12] = p[offset - uploadState.receivedBytes];
  }
  if (uploadState.receivedBytes < 14 && uploadState.receivedBytes + n >= 14 &&
      (uploadState.imageChip[0] | (uint16_t(uploadState.imageChip[1]) << 8)) != CONFIG_IDF_FIRMWARE_CHIP_ID) {
    cancelUpload(PSTR("This image targets a different ESP32 chip.")); return;
  }
  if ((uploadState.receivedBytes && Update.write(&uploadState.lastByteWritten, 1) != 1) ||
      (n > 1 && Update.write(p, n-1) != n-1)) { cancelUpload(PSTR("Flash write failed.")); return; }
  for (size_t i = 0; i < n; ++i) {
    uploadState.crc ^= p[i];
    for (uint8_t b = 0; b < 8; ++b) uploadState.crc = (uploadState.crc >> 1) ^ (0xEDB88320UL & (0U - (uploadState.crc & 1U)));
  }
  uploadState.lastByteWritten = p[n-1]; uploadState.receivedBytes += n;
  yield();
}
void finishUpload() {
  if (!allowSettingsChange()) return;
  if (!validUploadToken()) { sendFlashText(403, PSTR("Upload session expired.")); return; }
  const bool receivedByte = uploadState.statusValue == UploadPhase::Received;
  uploadState.token[0] = 0;
  if (!receivedByte) {
    PGM_P error = uploadState.error ? uploadState.error : PSTR("Incomplete transfer.");
    cancelUpload(error); sendFlashText(400, error); return;
  }
  if (Update.write(&uploadState.lastByteWritten, 1) != 1 || !Update.end()) {
    cancelUpload(PSTR("The ESP32 could not validate the image.")); sendFlashText(422, uploadState.error); return;
  }
  uploadState.statusValue = UploadPhase::Inactive;
  sendFlashText(200, PSTR("Firmware verified. The controller will restart."));
  scheduleRestart();
}
void handleControllerAction(bool resetDefaults) {
  if (!allowSettingsChange()) return;
  if (uploadState.token[0] || Update.isRunning()) {
    sendFlashText(409, PSTR("A firmware update is in progress.")); return;
  }
  if (resetDefaults) {
    if (web->arg("confirm") != "restore") {
      sendFlashText(400, PSTR("Confirm the factory restore.")); return;
    }
    std::unique_ptr<DeviceSettings> defaults(new (std::nothrow) DeviceSettings{});
    if (!defaults) { sendFlashText(503, PSTR("Not enough memory.")); return; }
    loadFactoryDefaults(*defaults);
    if (!saveSettings(*defaults)) {
      sendFlashText(503, PSTR("Could not save settings in NVS.")); return;
    }
    if (deviceSettings.oled) Oled::stop();
    sendFlashText(200, PSTR("Factory settings restored. The controller will restart."));
  } else {
    sendFlashText(200, PSTR("Restarting the controller."));
  }
  scheduleRestart();
}
// Static assets are compressed at build preparation time. Stream the exact
// binary length from program flash. The browser handles gzip decompression.
template <size_t N>
void sendAsset(PGM_P type, const uint8_t (&bytes)[N], bool cache = false) {
  web->sendHeader(F("Content-Encoding"), F("gzip"));
  web->sendHeader(F("Cache-Control"), cache ? F("private, max-age=86400") : F("no-cache"));
  web->send_P(200, type, reinterpret_cast<PGM_P>(bytes), N);
}
} // namespace

void registerWebSettings(WebServer &httpServer) {
  web = &httpServer;
  static const char *headers[] = {"X-Duco-Accion", "X-Duco-Carga"};
  web->collectHeaders(headers, 2);
  web->on("/", HTTP_GET, []() { sendAsset(PSTR("text/html; charset=utf-8"), Hydra::dashboard); });
  web->on("/ui.js", HTTP_GET, []() { sendAsset(PSTR("application/javascript; charset=utf-8"), Hydra::ui, true); });
  web->on("/es.json", HTTP_GET, []() { sendAsset(PSTR("application/json; charset=utf-8"), Hydra::spanish, true); });
  web->on("/gestion.css", HTTP_GET, []() { sendAsset(PSTR("text/css; charset=utf-8"), Hydra::style, true); });
  web->on("/hydra.svg", HTTP_GET, []() { sendAsset(PSTR("image/svg+xml"), Hydra::logo, true); });
  const auto consolePageHandler = []() { sendAsset(PSTR("text/html; charset=utf-8"), Hydra::consolePage); };
  web->on("/console", HTTP_GET, consolePageHandler);
  web->on("/consola", HTTP_GET, consolePageHandler);
  web->on("/api/consola", HTTP_GET, serveConsoleJson);
  const auto settingsPageHandler = []() { sendAsset(PSTR("text/html; charset=utf-8"), Hydra::configPage); };
  web->on("/settings", HTTP_GET, settingsPageHandler);
  web->on("/configuracion", HTTP_GET, settingsPageHandler);
  web->on("/api/configuracion", HTTP_POST, [](){ saveForm(false); });
  web->on("/api/reboot", HTTP_POST, [](){ handleControllerAction(false); });
  web->on("/api/restore", HTTP_POST, [](){ handleControllerAction(true); });
  web->on("/api/network", HTTP_POST, [](){ saveForm(true); });
  web->on("/api/scan", HTTP_POST, startScan);
  web->on("/api/scan", HTTP_GET, readScan);
  web->on("/firmware", HTTP_GET, []() { sendAsset(PSTR("text/html; charset=utf-8"), Hydra::firmwarePage); });
  web->on("/api/preparar", HTTP_POST, prepareUpload);
  web->on("/api/firmware", HTTP_POST, finishUpload, receiveUpload);
}
void serviceRestart() {
  if (scanPending && millis() - scanSince > 25000 && WiFi.scanComplete() != WIFI_SCAN_RUNNING) {
    WiFi.scanDelete();
    scanPending = false;
  }
  if (uploadState.token[0] && millis() - uploadState.lastActivity >= 120000) {
    cancelUpload(PSTR("Session expired.")); uploadState.token[0] = 0;
  }
  if (restartPending && millis() - restartSince >= 1200) ESP.restart();
}
