#include "DeviceSettings.h"
#include "Config.h"
#include <Preferences.h>

DeviceSettings deviceSettings{};
namespace {
constexpr char settingsNamespace[] = "hydra-master";
constexpr char settingsKey[] = "config-v1";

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
// One versioned NVS blob commits the configuration as a unit.
void loadSettings() {
  loadFactoryDefaults(deviceSettings);
  Preferences prefs;
  if (!prefs.begin(settingsNamespace, true)) return;
  DeviceSettings saved{};
  if (prefs.getBytesLength(settingsKey) == sizeof(saved) &&
      prefs.getBytes(settingsKey, &saved, sizeof(saved)) == sizeof(saved) &&
      validSettings(saved)) deviceSettings = saved;
  prefs.end();
}

bool saveSettings(const DeviceSettings &settings) {
  if (!validSettings(settings)) return false;
  Preferences prefs;
  if (!prefs.begin(settingsNamespace, false)) return false;
  const bool ok = prefs.putBytes(settingsKey, &settings, sizeof(settings)) == sizeof(settings);
  prefs.end();
  return ok;
}
