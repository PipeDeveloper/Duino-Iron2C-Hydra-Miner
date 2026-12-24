#include <Arduino.h>
#include <EEPROM.h>
#include <avr/io.h>
#include <avr/pgmspace.h>
#include <avr/interrupt.h>
#include <util/atomic.h>
#include <util/twi.h>
#include "Config.h"
#include "Bus.h"
#include "Worker.h"
#include "duco_hash.h"

#if !defined(__LGT8FX8P__) && !defined(__LGT8F__) && !defined(__AVR_ATmega328P__)
#error "Select an LGT8F328P target (lgt8fx core) or ATmega328P (simavr validation target)"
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
uint32_t candidate, startedUs, finishedMs;
bool haveFinished;
volatile uint32_t answer, computeUs, idleMs;
char digits[7]; // 0..65500 plus a terminator.
uint8_t digitCount;

// Direct single-cycle port access on standard PB5 (D13) boards, fallback otherwise.
inline void initLedPin() {
#if defined(PORTB) && defined(DDRB) && defined(PB5) && (LED_BUILTIN == 13)
  if (LED_ACTIVE_LOW) PORTB |= _BV(PB5); else PORTB &= uint8_t(~_BV(PB5));
  DDRB |= _BV(PB5);
#else
  digitalWrite(LED_BUILTIN, LED_ACTIVE_LOW ? HIGH : LOW);
  pinMode(LED_BUILTIN, OUTPUT);
#endif
}

inline void setLedActive(bool activeLevel) {
  const bool high = activeLevel != (LED_ACTIVE_LOW != 0);
#if defined(PORTB) && defined(PB5) && (LED_BUILTIN == 13)
  if (high) PORTB |= _BV(PB5); else PORTB &= uint8_t(~_BV(PB5));
#else
  digitalWrite(LED_BUILTIN, high ? HIGH : LOW);
#endif
}

// Query EEPROM capacity portably across dbuezas/lgt8fx, legacy Larduino cores, and AVR cores.
template <typename T>
auto queryEepromLength(T &e, int) -> decltype(e.length(), uint16_t()) {
  return uint16_t(e.length());
}
template <typename T>
uint16_t queryEepromLength(T &, long) {
#ifdef E2END
  return uint16_t(E2END) + 1U;
#else
  return 0;
#endif
}
inline uint16_t eepromCapacity() { return queryEepromLength(EEPROM, 0); }

inline void updateEepromByte(uint16_t index, uint8_t value) {
  if (EEPROM.read(index) != value) EEPROM.write(index, value);
}

// The last two usable EEPROM bytes hold the address and its complement.
void saveAddress(uint8_t value) {
  const uint16_t len = eepromCapacity();
  if (len < 4) return;
  updateEepromByte(len - 2, value);
  updateEepromByte(len - 1, uint8_t(~value));
}

uint8_t loadAddress() {
#if WORKER_SLOT > 0
  const uint8_t selected = addressFor(WORKER_SLOT);
  saveAddress(selected);
  return selected;
#else
  const uint16_t len = eepromCapacity();
  if (len < 4) return setupAddress;
  const uint8_t stored = EEPROM.read(len - 2);
  const uint8_t check = EEPROM.read(len - 1);
  if (assigned(stored) && uint8_t(~stored) == check) return stored;
  // Import the old Tiny Slave slot without modifying byte 0.
  const uint8_t legacy = EEPROM.read(0);
  if (!legacy || legacy > 12) return setupAddress;
  const uint8_t selected = addressFor(legacy);
  saveAddress(selected);
  return selected;
#endif
}

void serviceLed() {
  if (ledPhase == LedPhase::Idle && !pendingFlashes) return;
  const uint32_t now = millis();
  if (ledPhase == LedPhase::On) {
    if (now - ledChangedMs < 100) return;
    setLedActive(false);
    ledPhase = LedPhase::Gap;
    ledChangedMs = now;
    return;
  }
  if (ledPhase == LedPhase::Gap && now - ledChangedMs < 150) return;
  if (pendingFlashes) {
    ATOMIC_BLOCK(ATOMIC_RESTORESTATE) { --pendingFlashes; }
    setLedActive(true);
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

// Advances canonical decimal digits[] by 10^trailingZeros (0 -> +1, 1 -> +10, 2 -> +100).
void advanceDigitsPow10(uint8_t trailingZeros) {
  uint8_t i = uint8_t(digitCount - trailingZeros);
  while (i && digits[i - 1] == '9') digits[--i] = '0';
  if (i) {
    ++digits[i - 1];
  } else {
    digits[0] = '1';
    for (uint8_t z = 1; z <= digitCount; ++z) digits[z] = '0';
    ++digitCount;
    digits[digitCount] = 0;
    return;
  }
  for (uint8_t z = uint8_t(digitCount - trailingZeros); z < digitCount; ++z)
    digits[z] = '0';
}

inline void finishJob(bool found, uint32_t finalNonce) {
  const uint32_t elapsed = micros() - startedUs;
  ATOMIC_BLOCK(ATOMIC_RESTORESTATE) {
    if (state == Mining) {
      answer = finalNonce;
      computeUs = elapsed;
      finishedMs = millis();
      haveFinished = true;
      state = found ? Found : Exhausted;
    }
  }
}

void enableTwi() {
  TWAR = address << 1;
  TWCR = _BV(TWINT) | _BV(TWEN) | _BV(TWEA) | _BV(TWIE);
}

void serviceTwiTimeout() {
  if (PINC & _BV(PC5)) { watchingClock = false; return; }
  const uint32_t now = millis();
  if (!watchingClock || twiProgress) {
    twiProgress = false;
    watchingClock = true;
    lastClockProgress = now;
    return;
  }
  if (now - lastClockProgress < 100) return;
  ATOMIC_BLOCK(ATOMIC_RESTORESTATE) {
    if (!(PINC & _BV(PC5)) && !twiProgress) {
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
      infoPending = false;
      rxCount = rxCrc = 0; overflow = false; break;
    case TW_SR_DATA_ACK:
      if (rxCount < sizeof(rx)) {
        const uint8_t data = TWDR;
        rx[rxCount++] = data;
        rxCrc = crcByte(rxCrc, data);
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
#if (defined(__LGT8FX8P__) || defined(__LGT8F__)) && (F_CPU >= 32000000UL) && defined(CLKPR)
  // Enforce 1:1 system clock divider within the 4-cycle hardware window.
  ATOMIC_BLOCK(ATOMIC_RESTORESTATE) {
    uint8_t unlock = 0x80;
    asm volatile(
      "sts %1, %0 \n\t"
      "sts %1, __zero_reg__ \n\t"
      : "+d" (unlock)
      : "i" (_SFR_MEM_ADDR(CLKPR))
    );
  }
#endif
  address = loadAddress();
  initLedPin();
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
    candidate = 0; digits[0] = '0'; digits[1] = 0; digitCount = 1;
    startedUs = micros();
    prepareHash(ducoJob, active.prefix, active.target);
  }
  if (state != Mining) return;

  const uint32_t remaining = active.limit - candidate;

  // Fast path 1: 2D Serpentine Gray century block (100 nonces, digits >= 3).
  // Checks state != Mining every decade (10 nonces) to keep TWI latency minimal.
  if (digitCount >= 3 && remaining >= 99U) {
    const bool tensRev = (ducoJob.lastLength == digitCount &&
                          ducoJob.lastDigits[digitCount - 2] == '4');
    uint8_t hitUnit = 0;
    for (uint8_t td = 0; td < 10U; ++td) {
      if (state != Mining) return;
      const uint8_t tDigit = grayDigitAt(tensRev, td);
      digits[digitCount - 2] = char('0' + tDigit);
      const bool unitRev = (ducoJob.lastLength == digitCount &&
                            ducoJob.lastDigits[digitCount - 1] == '4');
      if (searchDecade(ducoJob, digits, digitCount, unitRev, hitUnit)) {
        finishJob(true, candidate + 10UL * tDigit + hitUnit);
        return;
      }
    }
    if (remaining == 99U) {
      finishJob(false, active.limit);
    } else {
      candidate += 100UL;
      advanceDigitsPow10(2);
    }
    return;
  }

  // Fast path 2: 1D Serpentine Gray decade block (10 nonces, 1..5 digits).
  if (remaining >= 9U) {
    const bool unitRev = (ducoJob.lastLength == digitCount &&
                          ducoJob.lastDigits[digitCount - 1] == '4');
    uint8_t hitUnit = 0;
    if (searchDecade(ducoJob, digits, digitCount, unitRev, hitUnit)) {
      finishJob(true, candidate + hitUnit);
      return;
    }
    if (remaining == 9U) {
      finishJob(false, active.limit);
    } else {
      candidate += 10UL;
      advanceDigitsPow10(1);
    }
    return;
  }

  // Exact tail fallback (< 10 remaining nonces at the end of an exhausted range).
  const bool found = matchesNonce(ducoJob, digits, digitCount);
  if (found || candidate == active.limit) {
    finishJob(found, candidate);
  } else {
    ++candidate;
    advanceDigitsPow10(0);
  }
}
