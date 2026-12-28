#include <avr/io.h>

// On ATtiny25/45/85 (USIDR defined), the entire runtime and main() live in worker_usi.S (0 bytes C++).
// This file is compiled exclusively for the auxiliary simavr_check target (ATmega328P with TWDR).
#if !defined(USIDR) && defined(TWDR)

#include <avr/pgmspace.h>
#include <avr/interrupt.h>
#include <avr/wdt.h>
#include <util/twi.h>
#include "Profile.h"
#include "Bus.h"
#include "Worker.h"
#include "duco_hash.h"

#if !defined(SIGNATURE_0) || !defined(SIGNATURE_1) || !defined(SIGNATURE_2)
#error "The selected AVR device header must define all three MCU signature bytes"
#endif
static_assert(F_CPU > 0 && F_CPU <= UINT32_MAX, "F_CPU must fit the unsigned 32-bit field");

#define WORKER_LED_BIT PB5
#define WORKER_TIMSK   TIMSK0
#define WORKER_TIFR    TIFR0

using namespace Bus;

namespace {
constexpr uint8_t kFlagInfoPending     = 0x01;
constexpr uint8_t kFlagHaveTail        = 0x02;
constexpr uint8_t kFlagResultDelivered = 0x04;
constexpr uint8_t kFlagWatchingClock   = 0x08;
constexpr uint8_t kFlagHaveFinished    = 0x10;
constexpr uint8_t kFlagBusProgress     = 0x20;
constexpr uint8_t kFlagRxPending       = 0x40;
constexpr uint8_t kFlagTxIsInfo        = 0x80;

constexpr uint8_t kTicks100ms = uint8_t((100ULL * F_CPU + 8192000ULL) / 16384000ULL);
constexpr uint8_t kTicks125ms = uint8_t((125ULL * F_CPU + 8192000ULL) / 16384000ULL);

struct __attribute__((packed)) TxVars {
  uint16_t jobId;
  uint16_t answer16;
  uint32_t timeMetric;
  uint16_t idleMs16;
};

const uint8_t txMap[18] PROGMEM = {
  0xD8, 0x81, 0x82, 0x83,
  0, 1, 2, 3, 0x80, 0x80,
  4, 5, 6, 7, 8, 9, 0x80, 0x80
};

const DeviceInfo deviceInfo PROGMEM = {
  {SIGNATURE_0, SIGNATURE_1, SIGNATURE_2},
  {uint8_t(F_CPU), uint8_t(F_CPU >> 8), uint8_t(F_CPU >> 16), uint8_t(F_CPU >> 24)},
  {WorkerVersion::major, WorkerVersion::minor, WorkerVersion::patch}, version, capDeviceInfo
};

TxVars txVars;
volatile uint8_t flags;
uint8_t ioIdx, ioCrc, rxCmd, rxScratch;
volatile uint16_t timerOvf16;
volatile uint8_t  timerOvfHi;
uint16_t stagedLimit, activeLimit, candidate, finishedOvf16;
volatile uint8_t ledSteps;
uint8_t ledChanged8, lastClock8;

__attribute__((noinline)) uint8_t stepCrc(uint8_t c, uint8_t value) {
  return crcByte(c, value);
}

inline void setLedActive(bool activeLevel) {
  const bool high = activeLevel != (LED_ACTIVE_LOW != 0);
  if (high) PORTB |= _BV(WORKER_LED_BIT);
  else PORTB &= uint8_t(~_BV(WORKER_LED_BIT));
}

__attribute__((noinline)) uint8_t eeRead(uint16_t addr) {
  while (EECR & _BV(EEPE)) {}
  EEARH = uint8_t(addr >> 8);
  EEARL = uint8_t(addr);
  EECR |= _BV(EERE);
  return EEDR;
}

__attribute__((noinline)) void saveAddress(uint8_t value) {
  for (uint8_t k = 0; k < 2U; ++k) {
    const uint16_t addr = uint16_t(E2END - 1U + k);
    const uint8_t val = k ? uint8_t(~value) : value;
    if (eeRead(addr) == val) continue;
    cli();
    EEARH = uint8_t(addr >> 8);
    EEARL = uint8_t(addr);
    EEDR  = val;
    EECR  = uint8_t((EECR & uint8_t(~(_BV(EEPM1) | _BV(EEPM0)))) | _BV(EEMPE));
    EECR |= _BV(EEPE);
    sei();
  }
}

uint8_t loadAddress() {
#if WORKER_SLOT > 0
  const uint8_t selected = addressFor(WORKER_SLOT);
  saveAddress(selected);
  return selected;
#else
  const uint8_t stored = eeRead(uint16_t(E2END - 1));
  if (assigned(stored) && uint8_t(~stored) == eeRead(uint16_t(E2END))) return stored;
  return setupAddress;
#endif
}

__attribute__((noinline)) uint32_t readTimerTicks() {
  cli();
  const uint8_t tcnt = TCNT0;
  const uint16_t ovfLo = timerOvf16;
  const uint8_t ovfHi  = timerOvfHi;
  sei();
  return (uint32_t(ovfHi) << 24) | (uint32_t(ovfLo) << 8) | tcnt;
}

inline void enableBus() {
  TWAR = uint8_t(GPIOR1 << 1);
  TWCR = _BV(TWINT) | _BV(TWEN) | _BV(TWEA) | _BV(TWIE);
}

inline void onI2cWriteStart() {
  flags = uint8_t((flags & uint8_t(~kFlagInfoPending)) | kFlagRxPending);
  ioIdx = 0; ioCrc = 0; rxCmd = 0;
}

void onI2cWriteByte(uint8_t data) {
  const uint8_t idx = ioIdx;
  ioCrc = stepCrc(ioCrc, data);
  if (idx < 30) ioIdx = uint8_t(idx + 1U);
  if (idx == 0) { rxCmd = data; return; }
  if (idx == 1) { rxScratch = data; return; }
  const uint8_t cmd = rxCmd;
  if (cmd < Begin || cmd > Start || GPIOR1 == setupAddress) return;
  if (idx == 2) {
    const uint16_t id = uint16_t(rxScratch) | (uint16_t(data) << 8);
    if (cmd == Begin) {
      txVars.jobId = id;
      if (id != 0) GPIOR0 = Loading;
    } else if (GPIOR0 != Loading || id != txVars.jobId ||
               (cmd == Start && !(flags & kFlagHaveTail))) {
      rxCmd = 0;
    }
    return;
  }
  if (cmd == Begin) {
    if (idx <= 6) {
      if (idx == 3) stagedLimit = data;
      else if (idx == 4) stagedLimit |= uint16_t(data) << 8;
      else if (data != 0) stagedLimit = 0xFFFF;
      return;
    }
    if (idx <= 26 && txVars.jobId != 0) reinterpret_cast<uint8_t *>(ducoW)[idx - 7] = data;
  } else if (idx <= 22) {
    const uint8_t base = (cmd == Tail) ? 17U : 37U;
    reinterpret_cast<uint8_t *>(ducoW)[base + idx] = data;
  }
}

void finalizeRxFrame() {
  const uint8_t f = flags;
  if (!(f & kFlagRxPending)) return;
  flags = uint8_t(f & uint8_t(~kFlagRxPending));
  if (ioCrc != 0) {
    if (rxCmd >= Begin && rxCmd <= Start) { GPIOR0 = Idle; txVars.jobId = 0; }
    return;
  }
  const uint8_t len = ioIdx;
  if (rxCmd == GET_DEVICE_INFO && len == 2) flags |= kFlagInfoPending;
  else if (rxCmd == SetAddress && len == 3 && GPIOR1 == setupAddress && assigned(rxScratch)) GPIOR2 = rxScratch;
  else if (rxCmd == Begin && len == 28 && GPIOR1 != setupAddress) {
    if (txVars.jobId != 0 && stagedLimit <= maxNonce) {
      GPIOR0 = Loading;
      flags = uint8_t(flags & uint8_t(~(kFlagHaveTail | kFlagResultDelivered)));
    } else { GPIOR0 = Idle; txVars.jobId = 0; }
  } else if (rxCmd == Tail && len == 24 && GPIOR0 == Loading) flags |= kFlagHaveTail;
  else if (rxCmd == Start && len == 24 && GPIOR0 == Loading && (flags & kFlagHaveTail)) GPIOR0 = Ready;
}

inline void onI2cReadPrepare() {
  ioIdx = 0; ioCrc = 0;
  const uint8_t f = flags;
  if (f & kFlagInfoPending) flags = uint8_t((f & uint8_t(~kFlagInfoPending)) | kFlagTxIsInfo);
  else { flags = uint8_t(f & uint8_t(~kFlagTxIsInfo)); rxScratch = GPIOR0; }
}

uint8_t onI2cReadNext() {
  const bool isInfo = (flags & kFlagTxIsInfo) != 0;
  const uint8_t payloadLen = isInfo ? uint8_t(sizeof(DeviceInfo)) : 18U;
  const uint8_t idx = ioIdx;
  if (idx > payloadLen) { ioIdx = uint8_t(payloadLen + 2U); return 0xFF; }
  ioIdx = uint8_t(idx + 1U);
  if (idx == payloadLen) return ioCrc;
  uint8_t b;
  if (isInfo) b = pgm_read_byte(reinterpret_cast<const uint8_t *>(&deviceInfo) + idx);
  else {
    const uint8_t m = pgm_read_byte(txMap + idx);
    if (m < 10U) b = reinterpret_cast<const uint8_t *>(&txVars)[m];
    else if (m == 0x80U) b = 0;
    else if (m == 0x81U) b = version;
    else if (m == 0x82U) b = GPIOR1;
    else if (m == 0x83U) b = rxScratch;
    else b = magic;
  }
  ioCrc = stepCrc(ioCrc, b);
  return b;
}

inline void onI2cReadNack() {
  if (!(flags & kFlagTxIsInfo) && ioIdx == packetSize && rxScratch == Found &&
      !(flags & kFlagResultDelivered)) {
    flags |= kFlagResultDelivered;
    const uint8_t s = ledSteps;
    if (s < 60U) ledSteps = uint8_t(s + 2U);
  }
}
} // namespace

ISR(TIMER0_OVF_vect) {
  const uint16_t next = timerOvf16 + 1U;
  timerOvf16 = next;
  if (next == 0) ++timerOvfHi;
}

ISR(TWI_vect) {
  flags |= kFlagBusProgress;
  const uint8_t st = TW_STATUS;
  if (st == TW_SR_SLA_ACK) onI2cWriteStart();
  else if (st == TW_SR_DATA_ACK) onI2cWriteByte(TWDR);
  else if (st == TW_SR_STOP) finalizeRxFrame();
  else if (st == TW_ST_SLA_ACK) { finalizeRxFrame(); onI2cReadPrepare(); TWDR = onI2cReadNext(); }
  else if (st == TW_ST_DATA_ACK) TWDR = onI2cReadNext();
  else if (st == TW_ST_DATA_NACK) onI2cReadNack();
  else if (st == TW_BUS_ERROR) {
    flags = uint8_t(flags & uint8_t(~(kFlagInfoPending | kFlagRxPending)));
    ioIdx = 0;
    TWCR = _BV(TWINT) | _BV(TWSTO) | _BV(TWEN) | _BV(TWEA) | _BV(TWIE);
    return;
  }
  TWCR = _BV(TWINT) | _BV(TWEN) | _BV(TWEA) | _BV(TWIE);
}

extern "C" void initWorker() {
  cli();
  TCCR0A = 0;
  TCCR0B = _BV(CS01) | _BV(CS00);
  TCNT0  = 0;
  WORKER_TIFR   = _BV(TOV0);
  WORKER_TIMSK |= _BV(TOIE0);
  GPIOR1 = loadAddress();
  GPIOR0 = Idle;
  GPIOR2 = 0;
  setLedActive(false);
  DDRB |= _BV(WORKER_LED_BIT);
  ledSteps = 4;
  ledChanged8 = uint8_t(-int8_t(kTicks125ms));
  enableBus();
  sei();
}

extern "C" void serviceWorker() {
#if WDT_EN
  wdt_reset();
#endif
  const uint8_t now8 = *reinterpret_cast<volatile const uint8_t *>(&timerOvf16);
  if ((PINC & _BV(PC5)) != 0) {
    cli(); flags = uint8_t(flags & uint8_t(~kFlagWatchingClock)); sei();
  } else {
    cli();
    const uint8_t f = flags;
    if (!(f & kFlagWatchingClock) || (f & kFlagBusProgress)) {
      flags = uint8_t((f & uint8_t(~kFlagBusProgress)) | kFlagWatchingClock);
      lastClock8 = now8;
    } else if (uint8_t(now8 - lastClock8) >= kTicks100ms) {
      flags = uint8_t(f & uint8_t(~(kFlagInfoPending | kFlagRxPending)));
      ioIdx = ioCrc = 0;
      TWCR = 0; enableBus();
      lastClock8 = now8;
    }
    sei();
  }

  const uint8_t steps = ledSteps;
  if (steps && uint8_t(now8 - ledChanged8) >= kTicks125ms) {
    cli();
    const uint8_t s = ledSteps;
    if (s) ledSteps = uint8_t(s - 1U);
    sei();
    if (s) { setLedActive(((s - 1U) & 1U) != 0U); ledChanged8 = now8; }
  }

  if (GPIOR2) {
    const uint8_t selected = GPIOR2;
    saveAddress(selected);
    cli(); GPIOR1 = selected; TWAR = uint8_t(selected << 1); GPIOR2 = 0; sei();
  }

  if (GPIOR0 == Ready) {
    cli();
    const uint16_t now16 = timerOvf16;
    if (GPIOR0 != Ready) { sei(); return; }
    activeLimit = stagedLimit;
    txVars.idleMs16 = (flags & kFlagHaveFinished) ? uint16_t(now16 - finishedOvf16) : 0U;
    GPIOR0 = Mining;
    sei();
    candidate = 0;
    txVars.timeMetric = readTimerTicks();
    invokeHydraPrepareJob();
  }

  if (GPIOR0 != Mining) return;
  const uint8_t found = invokeHydraCheckNonce(candidate);
  if (GPIOR0 != Mining) return;

  if (found || candidate == activeLimit) {
    const uint32_t elapsedUs = (readTimerTicks() - txVars.timeMetric) << 2;
    cli();
    if (GPIOR0 == Mining) {
      txVars.answer16   = candidate;
      txVars.timeMetric = elapsedUs;
      finishedOvf16     = timerOvf16;
      flags |= kFlagHaveFinished;
      GPIOR0 = found ? Found : Exhausted;
    }
    sei();
  } else {
    ++candidate;
  }
}

int main(void) __attribute__((OS_main));
int main(void) {
  initWorker();
  for (;;) serviceWorker();
}

#endif /* !defined(USIDR) && defined(TWDR) */
