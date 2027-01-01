#include <Arduino.h>
#include <WiFi.h>
#include <esp_system.h>
#include "HydraNetwork.h"
#include "DeviceSettings.h"
#include "src/boards/BoardProfile.h"
#include "HydraConsole.h"
#include <time.h>
#include <memory>
#include <new>
#include <stdlib.h>
#include "Config.h"
#include "Master.h"
#include "Panel.h"
#include "Oled.h"
#include "Link.h"
#include "AvrCatalog.h"
#include "Jobs.h"
#include "PoolNode.h"
#include "PoolSocket.h"

namespace {
enum class Phase : uint8_t { Missing, Test, Waiting, Banner, Job, Running, Feedback, WriteError };
struct Worker {
  PoolSocket socket;
  Phase phase = Phase::Missing;
  uint8_t address = 0, errors = 0, failures = 0;
  uint16_t token = 0, expected = 0;
  uint32_t feedbackSince = 0;
  uint32_t due = 0, deadline = 0, dispatched = 0, good = 0, bad = 0, limit = 0;
  float rate = 0; // Last representative rate for this worker.
  const char *requestedProfile = nullptr;
  float lastHps = 0;
  uint32_t calcUs = 0, idleMs = 0, sampleMs = 0, cycleMs = 0, nextPresence = 0;
  bool localSample = false;
  const char *incident = nullptr;
  Bus::DeviceInfo info{};
  uint8_t model = AvrCatalog::unqueried;
  FrameWrite writeFault = {};
};
// Keep state and pool sockets only for slots enabled in the saved configuration.
std::unique_ptr<Worker[]> workers;
uint8_t bySlot[Bus::count], activeCount;
bool workerMemoryError;
uint16_t pollIntervalMs;
IPAddress node;
uint16_t port;
uint8_t controllerMac[6];
bool nodeReady, wifiWasUp, credentialsOK;
bool ledConfigured, ledOn;
void setConnectionLed(bool on) {
  Board::writeLed(on);
  ledOn = on;
}
uint64_t uptimeMs;
uint32_t uptimeTick;
uint32_t totalAccepted, totalRejected, totalBlocks, previousDeliveries;
uint32_t nextLookup, nextDial, lastSummary, lastNodeReply;
char command[24];
uint8_t cmdLen, nextWorker, busHeld;
bool holdAfterWdt, busStarted, scanPending;
uint8_t scanIndex;
uint32_t bootMs, nextBusCheck, nextRecovery, recoveries;
bool recoveryRequested;
bool cmdOverflow;
constexpr char prefix[] = "ba29a15896fd2d792d5c4b60668bf2b9feebc51d";
constexpr uint8_t target50[20] = {0xd0,0xbe,0xba,0x88,0x3d,0x7e,0x8c,0xd1,0x19,0xea,0x2b,0x0e,0x09,0xb7,0x8f,0x60,0xf2,0x9e,0x09,0x68};
constexpr uint8_t target1000[20] = {0x04,0x89,0x43,0x45,0x7d,0x4a,0x20,0x74,0xf6,0xe4,0xf5,0x57,0xf7,0x83,0xc6,0x37,0x1e,0x37,0x4a,0x73};
bool elapsed(uint32_t now, uint32_t when) { return int32_t(now - when) >= 0; }
uint8_t number(const Worker &w) { return Bus::slotFor(w.address); }
const char *tier(float hps) {
  if (hps > 1000) return "DUE";
  if (hps > 550) return "ARM";
  if (hps > 380) return "MEGA";
  return "AVR";
}
void setPhase(Worker &w, Phase phase, uint32_t timeout = 10000) {
  w.phase = phase; w.deadline = millis() + timeout;
}
void forgetDevice(Worker &w) {
  w.model = AvrCatalog::unqueried;
  w.info = {};
}
void observeDevice(Worker &w, const Status &s) {
  // A reset can be visible even if the controller never saw an address NACK.
  if (s.state == Bus::Idle && !s.id && w.token) {
    forgetDevice(w);
    w.token = 0;
  }
  if (w.model == AvrCatalog::unqueried)
    w.model = readDeviceInfo(w.address, w.info) ? AvrCatalog::lookup(w.info) : AvrCatalog::unknown;
}
void retry(Worker &w, const char *reason, bool rescan, const FrameWrite *fault = nullptr) {
  char detail[96];
  w.writeFault = fault ? *fault : FrameWrite{};
  if (fault) formatWriteError(*fault, detail, sizeof(detail));
  Serial.printf("W%02u [0x%02X] %s\n", number(w), w.address, fault ? detail : reason);
  w.incident = reason;
  w.socket.reset(); w.errors = 0;
  if (w.failures < 5) ++w.failures;
  w.phase = fault ? Phase::WriteError : (rescan ? Phase::Missing : Phase::Waiting);
  w.due = millis() + (rescan ? 2500UL : 1000UL << w.failures) + number(w) * 31;
}
bool startJob(Worker &w, const char *prev, const uint8_t *target, uint32_t limit, bool test) {
  if (++w.token == 0) ++w.token;
  const FrameWrite sent = deliver(w.address, w.token, prev, target, limit);
  if (!sent.ok()) {
    if (sent.result.busError == I2cMaster::BusError::AddressNack) forgetDevice(w);
    retry(w, "I2C write failed", true, &sent); return false;
  }
  w.limit = limit; w.errors = 0; w.dispatched = millis(); w.due = w.dispatched + 20;
  // Allow for slow internal clocks and variable difficulty. Use the measured
  // rate to budget enough time to search the full nonce range.
  uint32_t timeout = w.rate > 1 ? uint32_t((limit + 1) * 2400.0f / w.rate) + 15000 : 120000;
  setPhase(w, test ? Phase::Test : Phase::Running, timeout);
  return true;
}
void startTest(Worker &w, bool shortTest) {
  w.expected = shortTest ? 50 : 1000;
  startJob(w, prefix, shortTest ? target50 : target1000, w.expected, true);
}
void ask(Worker &w) {
  char message[150];
  w.requestedProfile = tier(w.rate > 0 ? w.rate : INITIAL_ATMEGA8_HPS);
  int n = snprintf(message, sizeof(message), "JOB,%s,%s,%s\n", deviceSettings.account, w.requestedProfile, deviceSettings.miningKey);
  if (n < 0 || size_t(n) >= sizeof(message) || !w.socket.sendText(message)) {
    retry(w, "Job request failed", false); return;
  }
  setPhase(w, Phase::Job);
}
// I2C v1 provides elapsed time and the answer, with no work counter.
// Use only known worker builds. LGT8F328P shares a signature with ATmega328P.
bool has328Accounting(const Worker &w) {
  if (w.model >= AvrCatalog::count || w.limit > Bus::maxNonce) return false;
  const Bus::DeviceInfo &info = w.info;
  if (info.protocol != Bus::version || !(info.capabilities & Bus::capDeviceInfo) ||
      info.signature[0] != 0x1E || info.signature[1] != 0x95 || info.firmware[0] != 1)
    return false;
  const uint32_t hz = Bus::read32(info.clockHz);
  if (w.model == AvrCatalog::lgtProfile)
    return info.signature[2] == 0x0F && (hz == 16000000UL || hz == 32000000UL) &&
           info.firmware[1] == 1 && info.firmware[2] == 0;
  return (hz == 8000000UL || hz == 16000000UL) &&
         (info.signature[2] == 0x0F || info.signature[2] == 0x14 || info.signature[2] == 0x16) &&
         info.firmware[1] == 3 && info.firmware[2] == 1;
}

// Post-result telemetry only. Each completed block accounts for ten
// attempts. The final partial block is sequential. Complete blocks
// alternate direction, restarting at each change of decimal width.
uint32_t reportedAttempts328(uint32_t answer, uint32_t limit) {
  const uint32_t digit = answer % 10;
  const uint32_t base = answer - digit;
  if (limit - base < 9) return answer + 1;
  static const uint8_t position[10] = {1, 4, 6, 5, 10, 9, 7, 8, 2, 3};
  const uint32_t first = base >= 10000 ? 10000 : base >= 1000 ? 1000 :
                         base >= 100 ? 100 : base >= 10 ? 10 : 0;
  const bool reverse = ((base - first) / 10) % 2 != 0;
  return base + (reverse ? 11 - position[digit] : position[digit]);
}

void result(Worker &w, const Status &s) {
  if (s.state != Bus::Found || !s.us || s.nonce > w.limit) {
    retry(w, "Search exhausted or invalid result", true); return;
  }
  const bool local = w.phase == Phase::Test;
  if (local && s.nonce != w.expected) { retry(w, "Test vector mismatch", true); return; }
  uint32_t now = millis();
  w.cycleMs = w.calcUs && w.localSample == local ? now - w.sampleMs : 0;
  w.calcUs = s.us; w.idleMs = s.idle; w.sampleMs = now; w.localSample = local;
  const bool account328 = has328Accounting(w);
  const uint32_t attempts = account328 ? reportedAttempts328(s.nonce, w.limit) : s.nonce + 1;
  const float hps = attempts * 1000000.0f / s.us;
  w.lastHps = hps;
  w.incident = nullptr;
  Serial.printf("W%02u %s nonce=%lu calc=%lu ms i2c_and_compute=%lu ms avr_idle=%lu ms H/s=%.1f\n",
                number(w), w.phase == Phase::Test ? "LOCAL" : "POOL", (unsigned long)s.nonce,
                (unsigned long)(s.us / 1000), (unsigned long)(millis() - w.dispatched),
                (unsigned long)s.idle, hps);
  if (w.phase == Phase::Test) {
    Serial.printf("W%02u OK nonce=%u\n", number(w), w.expected);
    w.rate = hps;
    startTest(w, false); return;
  }
  // The AVR measured the duration and nonce before the pool verdict.
  if (s.us >= 100000) w.rate = hps;
  // Derive a stable slot ID from the controller MAC, legacy device marker and I2C address.
  // Report the rate using the official AVR client convention.
  char rig[rigNameCapacity];
  makePoolName(number(w) - 1, rig);
  char msg[144];
  const double poolHps = account328 ? double(hps) : s.nonce * 1000000.0 / s.us;
  int n = snprintf(msg, sizeof(msg), "%lu,%.2f,DuinoI2C-M8 " MASTER_VERSION ",%s,DUCOID%02X%02X%02X%02X%02X%02X08%02X\n",
                   (unsigned long)s.nonce, poolHps, rig,
                   controllerMac[0], controllerMac[1], controllerMac[2], controllerMac[3],
                   controllerMac[4], controllerMac[5], w.address);
  if (n < 0 || size_t(n) >= sizeof(msg) || !w.socket.sendText(msg)) {
    retry(w, "Session lost before submission", false); return;
  }
  w.feedbackSince = millis();
  setPhase(w, Phase::Feedback);
}
void pollWorker(Worker &w, uint32_t now) {
  if (elapsed(now, w.deadline)) { retry(w, "Computation timed out", true); return; }
  if (!elapsed(now, w.due)) return;
  w.due = now + pollIntervalMs;
  Status s;
  const bool present = readStatus(w.address, s);
  if (!present || s.id != w.token || s.state < Bus::Ready) {
    if (++w.errors >= 4) {
      if (!present) forgetDevice(w);
      retry(w, "Invalid I2C status or AVR reset", true);
    }
    return;
  }
  w.errors = 0;
  if (s.state == Bus::Found || s.state == Bus::Exhausted) result(w, s);
}
unsigned poolSessionCount() {
  unsigned sessions = 0;
  for (uint8_t i = 0; i < activeCount; ++i) sessions += workers[i].socket.active();
  return sessions;
}

// Serve the oldest eligible slot first when there are more workers than TCP resources.
Worker *nextPoolCandidate(uint32_t now) {
  Worker *oldest = nullptr;
  for (uint8_t i = 0; i < activeCount; ++i) {
    Worker &w = workers[i];
    if (w.phase != Phase::Waiting || !elapsed(now, w.due)) continue;
    if (!oldest || now - w.due > now - oldest->due) oldest = &w;
  }
  return oldest;
}
void handleReply(Worker &w, char *msg) {
  if (w.phase == Phase::Banner) {
    if (msg[0] < '0' || msg[0] > '9') { retry(w, "Invalid pool greeting", false); return; }
    ask(w); return;
  }
  if (w.phase == Phase::Job) {
    uint8_t target[20]; uint32_t limit;
    if (!decodeJob(msg, target, limit)) {
      Serial.printf("W%02u job reply: %.100s\n", number(w), msg);
      retry(w, "Invalid job or difficulty outside the AVR range", false); return;
    }
    lastNodeReply = millis();
    startJob(w, msg, target, limit, false); return;
  }
  if (w.phase == Phase::Feedback) {
    char *detail = strchr(msg, ',');
    if (detail) *detail++ = 0;
    ShareEvent logEvent;
    if (!strcmp(msg, "GOOD") || !strcmp(msg, "BLOCK")) {
      logEvent = !strcmp(msg, "BLOCK") ? ShareEvent::Block : ShareEvent::Accepted;
      ++w.good; ++totalAccepted;
      if (logEvent == ShareEvent::Block) ++totalBlocks;
    } else if (!strcmp(msg, "BAD")) {
      logEvent = ShareEvent::Rejected;
      ++w.bad; ++totalRejected;
    } else { retry(w, "Unknown pool reply", false); return; }
    w.failures = 0; lastNodeReply = millis();
    logShare(logEvent, number(w), totalAccepted, totalRejected, w.calcUs, w.lastHps,
                w.limit / 100, lastNodeReply - w.feedbackSince, uptimeMs / 1000, w.requestedProfile, detail);
    Serial.printf("W%02u %s %s accepted=%lu rejected=%lu\n", number(w), msg,
                  detail ? detail : "", (unsigned long)w.good, (unsigned long)w.bad);
    const uint32_t now = millis();
    Worker *waiting = nextPoolCandidate(now);
    if (waiting && (poolSessionCount() >= PoolLimits::sessions || now - waiting->due >= 15000)) {
      w.socket.reset();
      w.due = now;
      w.phase = Phase::Waiting;
    } else ask(w);
  }
}
void tick(Worker &w, uint32_t now) {
  if (w.phase == Phase::Missing || w.phase == Phase::WriteError) {
    if (!elapsed(now, w.due)) return;
    w.due = now + 3000;
    Status s;
    const char *reasonText = nullptr;
    if (readStatus(w.address, s, &reasonText)) {
      Serial.printf("Detected W%02u at 0x%02X\n", number(w), w.address);
      observeDevice(w, s);
      w.token = s.id; w.incident = nullptr;
      if (deviceSettings.diagnosticMode) startTest(w, true);
      else { w.phase = Phase::Waiting; w.errors = 0; w.due = now; }
    } else {
      forgetDevice(w);
      w.phase = Phase::Missing;
      if (reasonText && reasonText != w.incident) {
        Serial.printf("W%02u status read: %s.\n", number(w), reasonText);
        w.incident = reasonText;
        w.writeFault = {};
      }
    }
    return;
  }
  if (w.phase == Phase::Test) { pollWorker(w, now); return; }
  if (w.phase == Phase::Waiting) {
    if (elapsed(now, w.nextPresence)) {
      w.nextPresence = now + 3000;
      Status s;
      if (!readStatus(w.address, s)) {
        if (++w.errors >= 2) {
          forgetDevice(w);
          retry(w, "No I2C response from worker", true);
        }
        return;
      }
      observeDevice(w, s);
      w.errors = 0;
    }
    if (!nodeReady || !elapsed(now, nextDial) || !elapsed(now, w.due)) return;
    if (poolSessionCount() >= PoolLimits::sessions || nextPoolCandidate(now) != &w) return;
    nextDial = now + 350;
    if (ESP.getFreeHeap() < 9000 || !w.socket.begin(node, port)) retry(w, "TCP resources or route unavailable", false);
    else setPhase(w, Phase::Banner);
    return;
  }
  w.socket.service();
  if (w.socket.bad()) { retry(w, "TCP connection closed", false); return; }
  if (w.phase == Phase::Running) { pollWorker(w, now); return; }
  if (char *msg = w.socket.takeLine()) handleReply(w, msg);
  else if (elapsed(now, w.deadline)) retry(w, "Pool timeout", false);
}
void network() {
  if (WiFi.status() != WL_CONNECTED) {
    if (wifiWasUp) {
      for (uint8_t k = 0; k < activeCount; ++k) {
        Worker &w = workers[k];
        if (w.phase != Phase::Missing && w.phase != Phase::Test && w.phase != Phase::WriteError) retry(w, "Wi-Fi disconnected", false);
      }
      nodeReady = false; wifiWasUp = false;
    }
    return;
  }
  if (!wifiWasUp) {
    wifiWasUp = true; nextLookup = millis(); WiFi.macAddress(controllerMac);
    Serial.printf("Wi-Fi connected: %s\n", WiFi.localIP().toString().c_str());
    if (!deviceSettings.diagnosticMode && credentialsOK && !deviceSettings.poolHost[0]) configTime(0, 0, "pool.ntp.org", "time.google.com");
  }
  if (deviceSettings.diagnosticMode || !credentialsOK) return;
  bool hasWaiting = false, hasSocket = false, hasJob = false;
  for (uint8_t k = 0; k < activeCount; ++k) {
    Worker &w = workers[k];
    hasWaiting |= w.phase == Phase::Waiting;
    hasSocket |= w.socket.active();
    hasJob |= w.phase == Phase::Running || w.phase == Phase::Feedback;
  }
  if (!hasWaiting) return;
  uint32_t now = millis();
  if (nodeReady && !hasJob && now - lastNodeReply > 60000) {
    nodeReady = false;
    nextLookup = now;
  }
  if (hasSocket) return; // Wait for the last pending connections to expire before reopening TLS.
  if (!nodeReady && elapsed(now, nextLookup)) {
    nodeReady = pickPool(node, port);
    nextLookup = millis() + 15000;
    if (nodeReady) {
      lastNodeReply = millis(); nextDial = millis();
      Serial.printf("Pool %s:%u\n", node.toString().c_str(), port);
    }
  }
}

void scanOne() {
  const bool unassigned = scanIndex == Bus::count;
  const uint8_t addr = unassigned ? Bus::setupAddress : Bus::addressFor(scanIndex+1);
  Status s;
  if (readStatus(addr, s)) Serial.printf("0x%02X %s\n", addr, unassigned ? "UNASSIGNED" : "worker");
  if (unassigned) { scanPending = false; Serial.println(F("Scan complete.")); }
  else ++scanIndex;
}
void runCommand() {
  if (!strcmp(command, "start") || !strcmp(command, "iniciar")) {
    holdAfterWdt = false;
    recoveryRequested = true;
    Serial.println(F("I2C start requested. Checking bus state."));
    return;
  }
  if (!busStarted) {
    Serial.println(holdAfterWdt ? F("I2C paused after watchdog reset. Send start.") : F("I2C waiting for network startup."));
    return;
  }
  if (!strcmp(command, "scan")) {
    scanIndex = 0; scanPending = true;
    Serial.println(F("Scanning I2C addresses..."));
    return;
  }
  if (!strncmp(command, "assign ", 7) || !strncmp(command, "asignar ", 8)) {
    const char *slot = strchr(command, ' ') + 1;
    char *end; long n = strtol(slot, &end, 10);
    if (end == slot || *end || n < 1 || n > Bus::count) { Serial.println(F("Use assign 1..36")); return; }
    uint8_t addr = Bus::addressFor(n);
    const auto probe = I2cMaster::writeBytes(addr, nullptr, 0);
    if (probe.ok()) { Serial.println(F("Slot already in use.")); return; }
    if (probe.busError != I2cMaster::BusError::AddressNack) {
      Serial.printf("Could not verify slot: %s.\n", I2cMaster::describeError(probe.busError)); return;
    }
    Status s;
    if (!readStatus(Bus::setupAddress, s)) { Serial.println(F("No worker at 0x30.")); return; }
    uint8_t b[3] = {Bus::SetAddress, addr, 0};
    if (writeFrame(Bus::setupAddress, b, 2).ok()) {
      Serial.println(F("Command sent. Run scan to check the new address."));
    } else Serial.println(F("I2C write failed."));
    return;
  }
  Serial.println(F("Commands: start | scan | assign 1..36"));
}
void console() {
  while (Serial.available()) {
    const char c = Serial.read();
    if (c == '\n' || c == '\r') {
      if (cmdLen && !cmdOverflow) { command[cmdLen] = 0; runCommand(); }
      cmdLen = 0; cmdOverflow = false;
    } else if (cmdLen < sizeof(command) - 1) command[cmdLen++] = c;
    else cmdOverflow = true;
  }
}
void displayStep(uint32_t now) {
  if (!deviceSettings.oled) return;
  if (Oled::due(now)) {
    Oled::Reading r{};
    r.enabled = activeCount;
    r.connected = WiFi.status() == WL_CONNECTED;
    r.rssi = r.connected ? WiFi.RSSI() : 0;
    r.apActive = accessPointAvailable();
    r.apClients = r.apActive ? WiFi.softAPgetStationNum() : 0;
    r.stationSsid = deviceSettings.ssid;
    r.apSsid = deviceSettings.apSSID;
    strlcpy(r.local, r.connected ? WiFi.localIP().toString().c_str() : "-", sizeof(r.local));
    strlcpy(r.ap, r.apActive ? WiFi.softAPIP().toString().c_str() : "-", sizeof(r.ap));
    for (uint8_t i=0; i<activeCount; ++i) {
      const auto &w = workers[i];
      if (w.phase == Phase::Missing) continue;
      ++r.detected;
      if (w.phase == Phase::WriteError || !w.calcUs || now-w.sampleMs > 60000) continue;
      r.total += w.lastHps;
      ++r.samples;
    }
    Oled::refresh(deviceSettings.oled, now, r, deviceSettings.refreshSeconds);
    return;
  }
  Oled::service(now);
}
void serviceBus(bool networkReady) {
  if (holdAfterWdt) return;
  const uint32_t now = millis();
  if (!busStarted) {
    const uint32_t age = now - bootMs;
    if (age < 5000 || (!networkReady && *deviceSettings.ssid && age < 16000)) return;
    I2cMaster::beginBus();
    busStarted = true;
    Serial.println(F("I2C: workers enabled."));
  }
  if (busHeld && !recoveryRequested && !elapsed(now, nextBusCheck)) return;
  uint8_t held = I2cMaster::lowLines();
  const bool manual = recoveryRequested;
  if (manual || (held && (!busHeld || elapsed(now, nextRecovery)))) {
    recoveryRequested = false;
    ++recoveries;
    held = I2cMaster::recoverBus();
    nextRecovery = millis() + 1000;
    if (manual) Serial.printf("I2C after recovery: %s.\n", held ? lineFault(held) : "bus idle");
  }
  if (held != busHeld) {
    if (held) Serial.printf("I2C waiting: %s. Automatic recovery enabled.\n", lineFault(held));
    else Serial.println(F("I2C: lines released."));
    busHeld = held;
  }
  if (held) {
    nextBusCheck = millis() + 100; return;
  }
  if (scanPending) { scanOne(); return; }
  if (activeCount) {
    tick(workers[nextWorker], now);
    nextWorker = (nextWorker + 1) % activeCount;
  }
  displayStep(millis());
}
bool csvField(const char *s) { return *s && !strpbrk(s, ",\r\n"); }
} // namespace

void initMaster() {
  Serial.begin(115200); Serial.println();
  loadSettings();
  ledConfigured = deviceSettings.ledEnabled && Board::ledUsable(deviceSettings.sdaPin, deviceSettings.sclPin);
  if (ledConfigured) {
    Board::initLed();
    setConnectionLed(false);
  }
  bootMs = millis();
  const auto reason = esp_reset_reason();
  holdAfterWdt = reason == ESP_RST_WDT || reason == ESP_RST_TASK_WDT || reason == ESP_RST_INT_WDT;
  memset(bySlot, 0xFF, sizeof(bySlot));
  uint8_t requested = 0;
  for (uint8_t i = 0; i < Bus::count; ++i) if (deviceSettings.active(i)) ++requested;
  if (requested) workers.reset(new (std::nothrow) Worker[requested]);
  workerMemoryError = requested && !workers;
  if (workerMemoryError) Serial.println(F("Not enough RAM for enabled workers. Reduce the worker count in Settings."));
  if (workers) for (uint8_t i = 0; i < Bus::count; ++i) {
    if (!deviceSettings.active(i)) continue;
    bySlot[i] = activeCount;
    workers[activeCount++].address = Bus::addressFor(i+1);
  }
  // Allow time for results, new jobs, network traffic and the shared display.
  pollIntervalMs = activeCount <= 12 ? 40 : 6U * activeCount;
  Serial.printf("Slots=%u active=%u poll=%u ms OLED=0x%02X\n", deviceSettings.slots, activeCount, pollIntervalMs, deviceSettings.oled);
  Serial.printf("Duino Iron2C Hydra Miner " MASTER_VERSION " | %s | %s | GPIO SDA=%u SCL=%u | %lu Hz\n",
        Board::name, !deviceSettings.diagnosticMode ? "POOL" : "LOCAL", deviceSettings.sdaPin, deviceSettings.sclPin, (unsigned long)I2C_HZ);
  Serial.println(F("Serial 115200 baud, newline. Commands: start | scan | assign 1..36"));
  if (holdAfterWdt) Serial.println(F("I2C paused after watchdog reset. Send start to test the workers."));
  initPanel();
  credentialsOK = csvField(deviceSettings.account) && csvField(deviceSettings.miningKey) && csvField(deviceSettings.rigName);
  beginNetwork();
  if (!deviceSettings.diagnosticMode && !credentialsOK) Serial.println(F("Check your DUCO account in Settings."));
}
void serviceMaster() {
  uint32_t now = millis();
  uptimeMs += uint32_t(now - uptimeTick); uptimeTick = now;
  serviceNetwork();
  const bool stationUp = WiFi.status() == WL_CONNECTED;
  if (ledConfigured && ledOn != stationUp) setConnectionLed(stationUp);
  servicePanel(stationUp, accessPointAvailable());
  console();
  network();
  serviceBus(stationUp || accessPointAvailable());
  const uint32_t sampleInterval = millis() - lastSummary;
  if (sampleInterval >= 30000) {
    lastSummary += sampleInterval; unsigned seen = 0; uint32_t good = 0, bad = 0;
    float hashRate = 0;
    for (uint8_t k = 0; k < activeCount; ++k) {
      Worker &w = workers[k];
      if (w.phase != Phase::Missing) ++seen;
      good += w.good; bad += w.bad;
      if (w.phase != Phase::Missing && w.phase != Phase::WriteError && w.calcUs) hashRate += w.lastHps;
    }
    const uint32_t deliveries = good + bad;
    logSummary(seen, good, bad, hashRate, sampleInterval, deliveries - previousDeliveries, totalBlocks, uptimeMs / 1000);
    previousDeliveries = deliveries;
    Serial.printf("SUMMARY workers=%u/%u accepted=%lu rejected=%lu heap=%lu i2c_recoveries=%lu\n", seen,
                  activeCount, (unsigned long)good, (unsigned long)bad, (unsigned long)ESP.getFreeHeap(), (unsigned long)recoveries);
  }
  yield();
}

bool buildPanelJson(String &out, bool allSlots, PanelChunk flush) {
  const uint32_t now = millis();
  char line[200];
  const bool stationUp = WiFi.status() == WL_CONNECTED;
  const String ip = stationUp ? WiFi.localIP().toString() : String();
  const String apIp = accessPointAvailable() ? WiFi.softAPIP().toString() : String();
  const char *busState = workerMemoryError ? "Not enough RAM for enabled workers. Reduce the worker count in Settings."
                         : holdAfterWdt ? "Paused after watchdog reset. Send start via serial."
                         : !busStarted ? "Waiting for network startup"
                         : busHeld ? lineFault(busHeld) : "Active";
  int len = snprintf(line, sizeof(line),
      "{\"mode\":\"%s\",\"validAccount\":%u,\"uptime\":%lu,\"rssi\":%ld,\"heap\":%lu,"
      "\"busHz\":%lu,\"ip\":\"%s\",\"user\":",
      !deviceSettings.diagnosticMode ? "pool" : "local", (unsigned)credentialsOK, (unsigned long)(uptimeMs / 1000),
      (long)(stationUp ? WiFi.RSSI() : 0), (unsigned long)ESP.getFreeHeap(), (unsigned long)I2C_HZ, ip.c_str());
  if (len < 0 || size_t(len) >= sizeof(line) || !out.concat(line) ||
      !appendQuoted(out, deviceSettings.account) || !out.concat(",\"rig\":") || !appendQuoted(out, deviceSettings.rigName) ||
      !out.concat(",\"ssid\":") || !appendQuoted(out, deviceSettings.ssid)) return false;
  if (allSlots) {
    // Report the compile-time profile without probing GPIOs.
    if (!out.concat(",\"board\":") || !appendQuoted(out, Board::name)) return false;
    if (!out.concat(",\"i2cPins\":[")) return false;
    for (size_t i = 0; i < sizeof(Board::busPins); ++i) {
      if ((i && !out.concat(',')) || !out.concat(unsigned(Board::busPins[i]))) return false;
    }
    if (!out.concat(']')) return false;
    // Only the settings view needs the board and interface diagnostics.
    len = snprintf(line, sizeof(line),
        ",\"chipId\":\"%012llX\",\"cpuMHz\":%u,\"flashBytes\":%lu,\"radioChannel\":%u,\"apClients\":%u",
        (unsigned long long)(ESP.getEfuseMac() & 0xffffffffffffULL), unsigned(ESP.getCpuFreqMHz()),
        (unsigned long)ESP.getFlashChipSize(), unsigned(WiFi.channel()),
        unsigned(accessPointAvailable() ? WiFi.softAPgetStationNum() : 0));
    if (len < 0 || size_t(len) >= sizeof(line) || !out.concat(line) ||
        !out.concat(",\"staMac\":") || !appendQuoted(out, WiFi.macAddress().c_str()) ||
        !out.concat(",\"staGateway\":") || !appendQuoted(out, stationUp ? WiFi.gatewayIP().toString().c_str() : "") ||
        !out.concat(",\"staMask\":") || !appendQuoted(out, stationUp ? WiFi.subnetMask().toString().c_str() : "")) return false;
    if (flush) { flush(out); out.remove(0); }
    if (!out.concat(",\"hostname\":") || !appendQuoted(out, deviceSettings.hostname) ||
        !out.concat(",\"apSSID\":") || !appendQuoted(out, deviceSettings.apSSID) ||
        !out.concat(",\"apGateway\":") || !appendQuoted(out, deviceSettings.apGateway)) return false;
    snprintf(line, sizeof(line), ",\"apChannel\":%u,\"apOpen\":%u,\"sdaPin\":%u,\"sclPin\":%u,\"dxLabels\":%u,\"ledGpio\":%d,\"ledEnabled\":%u",
             deviceSettings.apChannel, !*deviceSettings.apKey, deviceSettings.sdaPin, deviceSettings.sclPin,
             0U, Board::ledAvailable ? Board::ledGpio : -1, deviceSettings.ledEnabled);
    if (!out.concat(line)) return false;
    snprintf(line, sizeof(line), ",\"refreshSeconds\":%u,\"legacyWpa\":%u,\"manualIPv4\":%u,\"openWifi\":%u,\"alwaysAP\":%u,\"ipv4\":[",
             deviceSettings.refreshSeconds, deviceSettings.legacyWpa, deviceSettings.manualIPv4, *deviceSettings.ssid && !*deviceSettings.wifi, deviceSettings.alwaysAP);
    if (!out.concat(line)) return false;
    for (unsigned i = 0; i < 5; ++i)
      if ((i && !out.concat(',')) || !appendQuoted(out, deviceSettings.ipv4[i])) return false;
    if (!out.concat(']')) return false;
  }
  if (!out.concat(",\"manualHost\":") || !appendQuoted(out, deviceSettings.poolHost)) return false;
  snprintf(line, sizeof(line), ",\"manualPort\":%u,\"poolState\":", unsigned(deviceSettings.poolPort));
  const char *statusValue = deviceSettings.diagnosticMode ? "Local diagnostics selected"
                     : !stationUp ? "Waiting for Wi-Fi" : !credentialsOK ? "Check the DUCO account"
                     : nodeReady ? "Node selected" : selectorStatus();
  if (!out.concat(line) || !appendQuoted(out, statusValue) || !out.concat(",\"node\":")) return false;
  if (nodeReady) {
    snprintf(line, sizeof(line), "%s:%u", node.toString().c_str(), port);
    if (!appendQuoted(out, line)) return false;
  } else if (!out.concat("null")) return false;
  if (!out.concat(",\"busState\":") || !appendQuoted(out, busState) ||
      !out.concat(",\"apIP\":") || !appendQuoted(out, apIp.c_str()) ||
      !out.concat(",\"wifiState\":") || !appendQuoted(out, stationUp ? "Connected" : wifiReason())) return false;
  len = snprintf(line, sizeof(line), ",\"wifiReason\":%u,\"recoveries\":%lu,\"slots\":%u,\"enabled\":%u,\"oled\":%u,\"oledReady\":%u,\"workers\":[",
                 unsigned(wifiReasonCode()), (unsigned long)recoveries, deviceSettings.slots, activeCount, deviceSettings.oled, Oled::online());
  if (len < 0 || size_t(len) >= sizeof(line) || !out.concat(line)) return false;
  // One compact row per slot. See renderWorker() in web/index.html.
  Worker inactive;
  bool first = true;
  for (uint8_t i=0;i<Bus::count;++i) {
    if (!allSlots && !deviceSettings.active(i)) continue;
    if (flush && out.length() > 740) { flush(out); out.remove(0); }
    inactive.address = Bus::addressFor(i+1);
    const Worker &w = bySlot[i] == 0xFF ? inactive : workers[bySlot[i]];
    len = snprintf(line, sizeof(line), "%s[%u,%u,%.1f,%lu,%lu,%lu,%lu,%u,%lu,%lu,",
        first ? "" : ",", w.address, (unsigned)w.phase, w.lastHps,
        (unsigned long)w.calcUs, (unsigned long)w.idleMs, (unsigned long)w.cycleMs,
        (unsigned long)(w.calcUs ? (now - w.sampleMs) / 1000 : 0),
        (unsigned)w.localSample, (unsigned long)w.good, (unsigned long)w.bad);
    if (len < 0 || size_t(len) >= sizeof(line) || !out.concat(line)) return false;
    if (w.incident) {
      const char *detail = w.incident;
      if (w.writeFault.command) {
        formatWriteError(w.writeFault, line, sizeof(line));
        detail = line;
      }
      if (!appendQuoted(out, detail)) return false;
    } else if (!out.concat("null")) return false;
    char rig[rigNameCapacity];
    makePoolName(i, rig);
    snprintf(line, sizeof(line), ",%u,%u", i+1, deviceSettings.enabled[i]);
    if (!out.concat(',') || !appendQuoted(out, rig) || !out.concat(line)) return false;
    if (w.model < AvrCatalog::count) {
      if (!out.concat(",\"") || !out.concat(FPSTR(AvrCatalog::entries[w.model].label)) ||
          !out.concat('"')) return false;
    } else if (!out.concat(",null")) return false;
    if (w.info.protocol) {
      snprintf(line, sizeof(line), ",\"%u.%u.%u\"",
               w.info.firmware[0], w.info.firmware[1], w.info.firmware[2]);
      if (!out.concat(line)) return false;
    } else if (!out.concat(",null")) return false;
    if (allSlots) {
      // null = not observed, zero = present without a reported clock.
      if (!out.concat(',')) return false;
      if (w.model == AvrCatalog::unqueried) {
        if (!out.concat("null")) return false;
      } else if (!out.concat((unsigned long)Bus::read32(w.info.clockHz))) return false;
    }
    if (!out.concat(']')) return false;
    first = false;
  }
  return out.concat("]}");
}
