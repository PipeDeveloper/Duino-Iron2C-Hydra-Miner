#include "DeviceSettings.h"
#include "Config.h"
#include <LittleFS.h>

DeviceSettings deviceSettings{};
namespace {
constexpr uint32_t v1 = 0x44554331, v2 = 0x44554332, v3 = 0x44554333, v4 = 0x44554334, v5 = 0x44554335, v6 = 0x44554336, v7 = 0x44554337, v8 = 0x44554338, formatMagic = 0x44554339;
constexpr char settingsFile[] = "/duco.cfg", temporaryFile[] = "/duco.tmp";

template<size_t N> bool nullTerminated(const char (&s)[N]) { return memchr(s, 0, N) != nullptr; }
bool validCsvSetting(const char *s) {
  if (!*s) return false;
  for (; *s; ++s) if ((unsigned char)*s < 32 || *s == 127 || *s == ',') return false;
  return true;
}
}
bool validName(const char *s) {
  if (!*s) return false;
  for (; *s; ++s) {
    if (!((*s >= 'a' && *s <= 'z') || (*s >= 'A' && *s <= 'Z') ||
          (*s >= '0' && *s <= '9') || *s == '-' || *s == '_')) return false;
  }
  return true;
}
bool validWifiPassword(const char *s) {
  const size_t n = strlen(s);
  if (n == 64) return strspn(s, "0123456789abcdefABCDEF") == n;
  return !n || (n >= 8 && n <= 63);
}
// Parse dotted decimal explicitly before passing values to the Wi-Fi core.
static bool ipv4Number(const char (&value)[16], uint32_t &result) {
  if (!nullTerminated(value)) return false;
  const char *p = value;
  result = 0;
  for (unsigned i = 0; i < 4; ++i) {
    unsigned octet = 0, digits = 0;
    while (*p >= '0' && *p <= '9') {
      if (++digits > 3) return false;
      octet = octet * 10 + (*p++ - '0');
    }
    if (!digits || octet > 255 || (i < 3 && *p++ != '.')) return false;
    result = (result << 8) | octet;
  }
  return !*p;
}
static bool unicast(uint32_t ip) { return ip >> 24 && (ip >> 24) != 127 && (ip >> 24) < 224; }
bool networkValid(const DeviceSettings &d) {
  if (d.alwaysAP > 1 || d.legacyWpa > 1 || d.manualIPv4 > 1) return false;
  uint32_t apGatewayNumber;
  if (!nullTerminated(d.apSSID) || !*d.apSSID || !nullTerminated(d.apKey) ||
      (*d.apKey && strlen(d.apKey) < 8) || d.apChannel < 1 || d.apChannel > 11 ||
      !ipv4Number(d.apGateway, apGatewayNumber) || !unicast(apGatewayNumber) ||
      (apGatewayNumber & 255) == 0 || (apGatewayNumber & 255) == 255) return false;
  for (const char *p = d.apSSID; *p; ++p)
    if (static_cast<unsigned char>(*p) < 32 || *p == 127) return false;
  uint32_t values[5]{};
  for (unsigned i = 0; i < 5; ++i) {
    if (!d.ipv4[i][0] && (!d.manualIPv4 || i >= 3)) continue;
    if (!ipv4Number(d.ipv4[i], values[i])) return false;
    if (i != 1 && !unicast(values[i])) return false;
  }
  if (!d.manualIPv4) return true;
  const uint32_t ip = values[0], gateway = values[2], mask = values[1], hosts = ~mask;
  if (!mask || hosts < 3 || (hosts & (hosts + 1))) return false;
  return ip != gateway && (ip & mask) == (gateway & mask) &&
         (ip & hosts) && (ip & hosts) != hosts && (gateway & hosts) && (gateway & hosts) != hosts;
}
bool validSettings(const DeviceSettings &d) {
  if (d.ledEnabled > 1 || !validI2cPins(d.sdaPin, d.sclPin)) return false;
  if (!nullTerminated(d.hostname) || !validName(d.hostname) || strchr(d.hostname, '_') ||
      d.hostname[0] == '-' || d.hostname[strlen(d.hostname)-1] == '-') return false;
  if (!nullTerminated(d.ssid) || !nullTerminated(d.wifi) || !nullTerminated(d.account) ||
      !nullTerminated(d.miningKey) || !nullTerminated(d.rigName) || !nullTerminated(d.poolHost)) return false;
  if (!validWifiPassword(d.wifi) || (*d.account && !validName(d.account)) || !validCsvSetting(d.miningKey) ||
      !validName(d.rigName) || d.diagnosticMode > 1) return false;
  if ((*d.poolHost != 0) != (d.poolPort != 0) ||
      strspn(d.poolHost, "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-") != strlen(d.poolHost)) return false;
  if (!networkValid(d) || d.refreshSeconds < 1 || d.refreshSeconds > 5) return false;
  if (!d.slots || d.slots > Bus::count || (d.oled && d.oled != 0x3C && d.oled != 0x3D)) return false;
  for (uint8_t i = 0; i < Bus::count; ++i) {
    if (d.enabled[i] > 1) return false;
    if (!nullTerminated(d.alias[i]) || !validName(d.alias[i])) return false;
    if (d.active(i)) {
      for (uint8_t j = 0; j < i; ++j) if (d.active(j) && !strcasecmp(d.alias[i], d.alias[j])) return false;
    }
  }
  return true;
}
// One bounded list and one bit string keep a 36-slot POST compact.
// Aliases cannot contain commas. Hidden slots retain their previous settings.
bool parseSlots(DeviceSettings &d, uint32_t count, uint32_t oled, const char *flags, const char *aliases) {
  if (!count || count > Bus::count || (oled && oled != 0x3C && oled != 0x3D) || strlen(flags) != count) return false;
  d.slots = count;
  d.oled = oled;
  for (uint8_t i = 0; i < count; ++i) {
    if (flags[i] != '0' && flags[i] != '1') return false;
    d.enabled[i] = flags[i] == '1';
    const char *end = strchr(aliases, ',');
    if ((end != nullptr) != (i + 1 < count)) return false;
    const size_t length = end ? size_t(end - aliases) : strlen(aliases);
    if (!length || length >= sizeof(d.alias[i])) return false;
    memset(d.alias[i], 0, sizeof(d.alias[i]));
    memcpy(d.alias[i], aliases, length);
    if (end) aliases = end + 1;
  }
  return true;
}
void makePoolName(uint8_t slotIndex, char (&workerName)[rigNameCapacity]) {
  snprintf(workerName, sizeof(workerName), "%s-%s", deviceSettings.rigName, deviceSettings.alias[slotIndex]);
}
static bool saveToFilesystem(const DeviceSettings &payloadData) {
  if (!validSettings(payloadData)) return false;
  File f = LittleFS.open(temporaryFile, "w");
  if (!f) return false;
  bool ok = f.write(reinterpret_cast<const uint8_t *>(&formatMagic), sizeof(formatMagic)) == sizeof(formatMagic)
         && f.write(reinterpret_cast<const uint8_t *>(&payloadData), sizeof(payloadData)) == sizeof(payloadData);
  f.flush();
  ok = ok && !f.getWriteError();
  f.close();
  // Verify the new file before the atomic LittleFS rename.
  File savedCopy = LittleFS.open(temporaryFile, "r");
  uint32_t id = 0;
  uint8_t chunk[64];
  ok = ok && savedCopy && savedCopy.size() == sizeof(id) + sizeof(payloadData)
       && savedCopy.read(reinterpret_cast<uint8_t *>(&id), sizeof(id)) == sizeof(id) && id == formatMagic;
  for (size_t offset = 0; ok && offset < sizeof(payloadData); offset += sizeof(chunk)) {
    const size_t left = sizeof(payloadData) - offset;
    const size_t n = left > sizeof(chunk) ? sizeof(chunk) : left;
    ok = savedCopy.read(chunk,n) == n && !memcmp(chunk, reinterpret_cast<const uint8_t *>(&payloadData)+offset,n);
  }
  savedCopy.close();
  if (ok && LittleFS.rename(temporaryFile, settingsFile)) return true;
  LittleFS.remove(temporaryFile);
  return false;
}
static void slotDefaults(DeviceSettings &d) {
  d.slots = DEFAULT_WORKER_COUNT;
  d.oled = 0;
  memset(d.enabled, 1, sizeof(d.enabled));
  for (uint8_t i = 0; i < Bus::count; ++i) snprintf(d.alias[i], sizeof(d.alias[i]), "%02u", i + 1);
}
void loadFactoryDefaults(DeviceSettings &d) {
  d = DeviceSettings{};
  strlcpy(d.poolHost, MANUAL_POOL_HOST, sizeof(d.poolHost));
  d.poolPort = MANUAL_POOL_PORT;
  strlcpy(d.ssid, WIFI_SSID, sizeof(d.ssid));
  strlcpy(d.wifi, WIFI_PASSWORD, sizeof(d.wifi));
  strlcpy(d.account, DUCO_USERNAME, sizeof(d.account));
  strlcpy(d.miningKey, MINING_KEY, sizeof(d.miningKey));
  strlcpy(d.rigName, RIG_NAME, sizeof(d.rigName));
  slotDefaults(d);
}
static void loadFromFilesystem(bool filesystemMounted) {
  deviceSettings = DeviceSettings{};
  if (filesystemMounted) {
    File f = LittleFS.open(settingsFile, "r");
    uint32_t id = 0;
    if (f && f.read(reinterpret_cast<uint8_t *>(&id), sizeof(id)) == sizeof(id)) {
      if (id == formatMagic && f.size() == sizeof(id) + sizeof(deviceSettings) &&
          f.read(reinterpret_cast<uint8_t *>(&deviceSettings), sizeof(deviceSettings)) == sizeof(deviceSettings) &&
          validSettings(deviceSettings)) return;
      // V8 (0.5.7) stored both GPIOs followed by one alignment byte.
      // Copy its fields, leaving the new LED preference at its factory value.
      constexpr size_t v8Fields = offsetof(DeviceSettings, ledEnabled);
      static_assert(v8Fields == 1019, "Unexpected v8 settings layout");
      if (id == v8 && f.size() == sizeof(id) + v8Fields + 1 &&
          f.read(reinterpret_cast<uint8_t *>(&deviceSettings), v8Fields) == v8Fields &&
          validSettings(deviceSettings)) return;
      // V7 ends with one padding byte after apChannel. Read only its actual fields
      // so both new pin fields retain their initialized board defaults.
      constexpr size_t v7Fields = offsetof(DeviceSettings, sdaPin);
      static_assert(v7Fields == 1017, "Unexpected v7 settings layout");
      if (id == v7 && f.size() == sizeof(id) + v7Fields + 1 &&
          f.read(reinterpret_cast<uint8_t *>(&deviceSettings), v7Fields) == v7Fields &&
          validSettings(deviceSettings)) return;
      constexpr size_t v6Fields = offsetof(DeviceSettings, apSSID);
      static_assert(v6Fields == 903, "Unexpected 0.4.4 settings layout");
      // Skip v6 tail padding so the new AP SSID retains its first byte.
      if (id == v6 && f.size() == sizeof(id) + v6Fields + 1 &&
          f.read(reinterpret_cast<uint8_t *>(&deviceSettings), v6Fields) == v6Fields) {
        if (!strncmp(deviceSettings.hostname, "duco-wemos", sizeof(deviceSettings.hostname)))
          strlcpy(deviceSettings.hostname, HYDRA_DEFAULT_HOSTNAME, sizeof(deviceSettings.hostname));
        if (validSettings(deviceSettings)) return;
      }
      constexpr size_t v5Size = offsetof(DeviceSettings, hostname);
      static_assert(v5Size == 870, "Unexpected 0.4.3 settings layout");
      if (id == v5 && f.size() == sizeof(id) + v5Size &&
          f.read(reinterpret_cast<uint8_t *>(&deviceSettings), v5Size) == v5Size &&
          validSettings(deviceSettings)) return;
      // 0.4.1 ends with one alignment byte. Read only the saved fields.
      constexpr size_t v4Fields = offsetof(DeviceSettings, alwaysAP);
      static_assert(v4Fields == 869, "Unexpected 0.4.1 settings layout");
      if (id == v4 && f.size() == sizeof(id) + v4Fields + 1 &&
          f.read(reinterpret_cast<uint8_t *>(&deviceSettings), v4Fields) == v4Fields &&
          validSettings(deviceSettings)) return;
      constexpr size_t oldSize = offsetof(DeviceSettings, refreshSeconds);
      static_assert(oldSize == 786, "Unexpected 0.4.0 settings layout");
      if (id == v3 && f.size() == sizeof(id) + oldSize &&
          f.read(reinterpret_cast<uint8_t *>(&deviceSettings), oldSize) == oldSize) {
        deviceSettings.legacyWpa = 1; // Preserve the previous minimum for existing routers.
        if (validSettings(deviceSettings)) return;
      }
      // V1/V2 stored 12 aliases at the same offset, followed by different tails.
      constexpr size_t prefix = offsetof(DeviceSettings, alias) + 12 * sizeof(deviceSettings.alias[0]);
      constexpr size_t tail = offsetof(DeviceSettings, slots) - offsetof(DeviceSettings, diagnosticMode);
      static_assert(prefix == 369 && tail == 67, "Old settings layout changed");
      if ((id == v1 || id == v2) && f.size() == sizeof(id) + prefix + (id == v1 ? 17 : tail)) {
        slotDefaults(deviceSettings);
        deviceSettings.legacyWpa = 1;
        if (f.read(reinterpret_cast<uint8_t *>(&deviceSettings), prefix) == prefix &&
            (id == v1 || f.read(&deviceSettings.diagnosticMode, tail) == tail)) {
          if (id == v1) {
            strlcpy(deviceSettings.poolHost, MANUAL_POOL_HOST, sizeof(deviceSettings.poolHost));
            deviceSettings.poolPort = MANUAL_POOL_PORT;
          }
          if (validSettings(deviceSettings)) {
            f.close();
            // Keep the old file intact until the user saves from Settings.
            Serial.println(F("Loaded legacy settings. Save in Settings to upgrade."));
            return;
          }
        }
      }
    }
  }
  loadFactoryDefaults(deviceSettings);
  // Leave the public defaults in memory until the first valid setup.
  if (filesystemMounted && (!*deviceSettings.ssid || !*deviceSettings.account)) {
    Serial.println(F("First setup pending. Open Settings on the controller dashboard."));
    return;
  }
  if (!filesystemMounted || !saveToFilesystem(deviceSettings)) {
    Serial.println(F("Settings storage unavailable. Check the filesystem size in Arduino IDE."));
  }
}

// Mount LittleFS only at startup and when saving settings.
// Release its caches before the pool selector allocates TLS buffers.
void loadSettings() {
  const bool filesystemMounted = LittleFS.begin();
  loadFromFilesystem(filesystemMounted);
  if (filesystemMounted) LittleFS.end();
}
bool saveSettings(const DeviceSettings &payloadData) {
  if (!LittleFS.begin()) return false;
  const bool ok = saveToFilesystem(payloadData);
  LittleFS.end();
  return ok;
}
