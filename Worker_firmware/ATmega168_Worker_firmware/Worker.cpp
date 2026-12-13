#include <Arduino.h>
#include <avr/io.h>
#include <avr/eeprom.h>
#include <avr/interrupt.h>
#include <util/atomic.h>
#include <util/twi.h>
#include "Config.h"
#include "Bus.h"
#include "Worker.h"
#include "duco_hash.h"
#if !defined(__AVR_ATmega168__) && !defined(__AVR_ATmega168A__) && \
    !defined(__AVR_ATmega168P__) && !defined(__AVR_ATmega168PA__)
#error "Select MiniCore > ATmega168, then Variant > 168 / 168A or 168P / 168PA"
#endif
#if !defined(SIGNATURE_0) || !defined(SIGNATURE_1) || !defined(SIGNATURE_2)
#error "The selected AVR device header must define all three MCU signature bytes"
#endif
static_assert(F_CPU > 0 && F_CPU <= UINT32_MAX, "F_CPU must fit the unsigned 32-bit field");
using namespace Bus;
namespace {
uint8_t address;
volatile uint8_t state = Idle, nextAddress;
volatile uint16_t jobId;
uint8_t rx[28], tx[packetSize], rxCount, txIndex;
uint8_t rxCrc, txSize;
volatile bool infoPending;
bool overflow, haveTail;
volatile bool twiProgress;
bool resultDelivered; // Only the TWI interrupt modifies this flag.
volatile uint8_t pendingFlashes;
enum class LedPhase : uint8_t { Idle, On, Gap };
LedPhase ledPhase;
uint32_t ledChangedMs;
bool watchingClock;
uint32_t lastClockProgress;
struct Job { char prefix[40]; uint8_t target[20]; uint32_t limit; };
Job staged, active;
DucoHashJob sha;
uint32_t candidate, startedUs, finishedMs;
bool haveFinished;
volatile uint32_t answer, computeUs, idleMs;
char digits[7]; // 0..65500 plus a terminator.
uint8_t digitCount;

// The last two EEPROM bytes hold the address and its complement.
void saveAddress(uint8_t value) {
  eeprom_update_byte((uint8_t *)(E2END - 1), value);
  eeprom_update_byte((uint8_t *)E2END, uint8_t(~value));
}
uint8_t loadAddress() {
#if WORKER_SLOT > 0
  const uint8_t selected = addressFor(WORKER_SLOT);
#else
  const uint8_t stored = eeprom_read_byte((const uint8_t *)(E2END - 1));
  const uint8_t check = eeprom_read_byte((const uint8_t *)E2END);
  if (assigned(stored) && uint8_t(~stored) == check) return stored;
  // Import the old Tiny Slave slot without modifying byte 0.
  const uint8_t legacy = eeprom_read_byte((const uint8_t *)0);
  if (!legacy || legacy > 12) return setupAddress;
  const uint8_t selected = addressFor(legacy);
#endif
  saveAddress(selected);
  return selected;
}

void serviceLed() {
  if (ledPhase == LedPhase::Idle && !pendingFlashes) return;
  const uint32_t now = millis();
  if (ledPhase == LedPhase::On) {
    if (now - ledChangedMs < 100) return;
    digitalWrite(LED_BUILTIN, LED_ACTIVE_LOW ? HIGH : LOW);
    ledPhase = LedPhase::Gap;
    ledChangedMs = now;
    return;
  }
  if (ledPhase == LedPhase::Gap && now - ledChangedMs < 150) return;
  if (pendingFlashes) {
    ATOMIC_BLOCK(ATOMIC_RESTORESTATE) { --pendingFlashes; }
    digitalWrite(LED_BUILTIN, LED_ACTIVE_LOW ? LOW : HIGH);
    ledPhase = LedPhase::On;
    ledChangedMs = now;
  } else {
    ledPhase = LedPhase::Idle;
  }
}

void receiveFrame() {
  if (overflow || rxCrc != 0) return;
  if (rxCount == 2 && rx[0] == GET_DEVICE_INFO) {
    infoPending = true;
    return;
  }
  if (rxCount < 3) return;
  if (rx[0] == SetAddress && rxCount == 3 && address == setupAddress && assigned(rx[1])) {
    nextAddress = rx[1];
    return;
  }
  if (address == setupAddress || rxCount < 4) return;
  const uint16_t id = read16(rx + 1);
  if (!id) return;
  if (rx[0] == Begin && rxCount == 28) {
    const uint32_t limit = read32(rx + 3);
    if (limit > maxNonce) return;
    state = Loading;
    haveTail = false;
    resultDelivered = false;
    jobId = id;
    staged.limit = limit;
    memcpy(staged.prefix, rx + 7, 20);
  } else if (id == jobId && state == Loading && rxCount == 24) {
    if (rx[0] == Tail) {
      memcpy(staged.prefix + 20, rx + 3, 20);
      haveTail = true;
    } else if (rx[0] == Start && haveTail) {
      memcpy(staged.target, rx + 3, 20);
      state = Ready;
    }
  }
}
// The constant payload lives in program flash. Reuse the status buffer and
// existing CRC routine only for the selected read.
const DeviceInfo deviceInfo PROGMEM = {
  {SIGNATURE_0, SIGNATURE_1, SIGNATURE_2},
  {uint8_t(F_CPU), uint8_t(F_CPU >> 8), uint8_t(F_CPU >> 16), uint8_t(F_CPU >> 24)},
  {WorkerVersion::major, WorkerVersion::minor, WorkerVersion::patch}, version, capDeviceInfo
};
static_assert(infoSize <= sizeof(tx), "Device info must fit the existing TX buffer");

void snapshot() {
  if (infoPending) {
    infoPending = false;
    memcpy_P(tx, &deviceInfo, sizeof(deviceInfo));
    tx[sizeof(deviceInfo)] = crc(tx, sizeof(deviceInfo));
    txSize = infoSize;
    return;
  }
  txSize = packetSize;
  tx[0] = magic; tx[1] = version; tx[2] = address; tx[3] = state;
  put16(tx + 4, jobId); put32(tx + 6, answer);
  put32(tx + 10, computeUs); put32(tx + 14, idleMs);
  tx[18] = crc(tx, 18);
}
void incrementDigits() {
  uint8_t i = digitCount;
  while (i && digits[i - 1] == '9') digits[--i] = '0';
  if (i) { ++digits[i - 1]; return; }
  digits[0] = '1';
  digits[digitCount++] = '0';
  digits[digitCount] = 0;
}
void enableTwi() {
  TWAR = address << 1;
  TWCR = _BV(TWINT) | _BV(TWEN) | _BV(TWEA) | _BV(TWIE);
}
// Recover from a controller reset in the middle of a byte without disturbing
// the current calculation or EEPROM.
void serviceTwiTimeout() {
  if (PINC & _BV(PINC5)) { watchingClock = false; return; }
  const uint32_t now = millis();
  if (!watchingClock || twiProgress) {
    twiProgress = false;
    watchingClock = true;
    lastClockProgress = now;
    return;
  }
  if (now - lastClockProgress < 100) return;
  ATOMIC_BLOCK(ATOMIC_RESTORESTATE) {
    if (!(PINC & _BV(PINC5)) && !twiProgress) {
      TWCR = 0;
      rxCount = txIndex = rxCrc = 0;
      overflow = infoPending = false;
      enableTwi();
    }
  }
  lastClockProgress = now;
}
} // namespace

ISR(TWI_vect) {
  twiProgress = true;
  switch (TW_STATUS) {
    case TW_SR_SLA_ACK:
      infoPending = false; // A new write supersedes any unread selection.
      rxCount = rxCrc = 0; overflow = false; break;
    case TW_SR_DATA_ACK:
      if (rxCount < sizeof(rx)) {
        const uint8_t data = TWDR;
        rx[rxCount++] = data;
        rxCrc = crcByte(rxCrc, data);  // A valid frame including its CRC has zero residue.
      } else overflow = true;
      break;
    case TW_SR_STOP:
      receiveFrame(); break;
    case TW_ST_SLA_ACK:
      snapshot(); txIndex = 0;
      TWDR = tx[txIndex++]; break;
    case TW_ST_DATA_ACK:
      if (txIndex < txSize) TWDR = tx[txIndex++];
      else { txIndex = txSize + 1; TWDR = 0xFF; }
      break;
    case TW_ST_DATA_NACK:
      // The controller ends a normal read with a NACK on the last byte.
      if (txSize == packetSize && txIndex == packetSize && tx[3] == Found && !resultDelivered) {
        resultDelivered = true;
        if (pendingFlashes < UINT8_MAX) ++pendingFlashes;
      }
      txIndex = 0;
      break;
    case TW_BUS_ERROR:
      infoPending = false;
      txIndex = 0;
      TWCR = _BV(TWINT) | _BV(TWSTO) | _BV(TWEN) | _BV(TWEA) | _BV(TWIE);
      return;
    default: break;
  }
  TWCR = _BV(TWINT) | _BV(TWEN) | _BV(TWEA) | _BV(TWIE);
}

void initWorker() {
  address = loadAddress();
  digitalWrite(LED_BUILTIN, LED_ACTIVE_LOW ? HIGH : LOW);
  pinMode(LED_BUILTIN, OUTPUT);
  pendingFlashes = 2;
  ledPhase = LedPhase::Idle;
  enableTwi();
  serviceLed();
}

void serviceWorker() {
  serviceTwiTimeout();
  serviceLed();
  if (nextAddress) {
    const uint8_t selected = nextAddress;
    saveAddress(selected);
    ATOMIC_BLOCK(ATOMIC_RESTORESTATE) {
      address = selected; TWAR = selected << 1; nextAddress = 0;
    }
  }
  if (state == Ready) {
    const uint32_t now = millis();
    bool acquired = false;
    ATOMIC_BLOCK(ATOMIC_RESTORESTATE) {
      if (state == Ready) {
        active = staged; state = Mining;
        idleMs = haveFinished ? now - finishedMs : 0;
        acquired = true;
      }
    }
    if (!acquired) return;
    candidate = 0; strcpy(digits, "0"); digitCount = 1;
    startedUs = micros();
    prepareHash(sha, active.prefix, active.target);
  }
  if (state != Mining) return;
  const bool found = matchesNonce(sha, digits, digitCount);
  if (found || candidate == active.limit) {
    const uint32_t elapsed = micros() - startedUs;
    ATOMIC_BLOCK(ATOMIC_RESTORESTATE) {
      if (state == Mining) {
        answer = candidate; computeUs = elapsed;
        finishedMs = millis(); haveFinished = true;
        state = found ? Found : Exhausted;
      }
    }
  } else {
    ++candidate; incrementDigits();
  }
}
