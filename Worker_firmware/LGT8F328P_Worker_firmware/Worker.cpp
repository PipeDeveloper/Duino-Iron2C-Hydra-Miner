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

#if HYDRA_LGT_TARGET
  #if !defined(__LGT8FX8P__) || !defined(__AVR_ATmega328P__)
    #error "Select the LGT8F328P variant, not the 328D or another AVR."
  #endif
  #include <WDT.h>
#elif !defined(HYDRA_HOST_TEST)
  #if !defined(__AVR_ATmega328P__) || F_CPU != 16000000UL
    #error "simavr_check requires an ATmega328P at 16 MHz."
  #endif
  #include <avr/wdt.h>
#endif
#if !defined(SIGNATURE_0) || !defined(SIGNATURE_1) || !defined(SIGNATURE_2)
#error "The selected AVR device header must define all three MCU signature bytes"
#endif
static_assert(F_CPU > 0 && F_CPU <= UINT32_MAX, "F_CPU must fit the unsigned 32-bit field");

using namespace Bus;

namespace {

// Timer1 runs free at F_CPU / 64:
//   32 MHz -> 2 us/tick (shift 1), 500 ticks/ms, coarse unit (256 ticks) = 0.512 ms
//   16 MHz -> 4 us/tick (shift 2), 250 ticks/ms, coarse unit (256 ticks) = 1.024 ms
//    8 MHz -> 8 us/tick (shift 3), 125 ticks/ms, coarse unit (256 ticks) = 2.048 ms
#if F_CPU == 32000000UL
constexpr uint8_t kTickShiftUs = 1;
constexpr uint16_t kTicksPerMs = 500;
constexpr uint16_t kCoarse100Ms = 195;
constexpr uint16_t kCoarse150Ms = 293;
constexpr uint16_t kCoarseUploadTimeout = 2250; // ~1.152 s
#elif F_CPU == 16000000UL
constexpr uint8_t kTickShiftUs = 2;
constexpr uint16_t kTicksPerMs = 250;
constexpr uint16_t kCoarse100Ms = 98;
constexpr uint16_t kCoarse150Ms = 146;
constexpr uint16_t kCoarseUploadTimeout = 1125; // ~1.152 s
#elif F_CPU == 8000000UL
constexpr uint8_t kTickShiftUs = 3;
constexpr uint16_t kTicksPerMs = 125;
constexpr uint16_t kCoarse100Ms = 49;
constexpr uint16_t kCoarse150Ms = 73;
constexpr uint16_t kCoarseUploadTimeout = 563;  // ~1.153 s
#else
#error "Unsupported F_CPU for Timer1 /64 timebase"
#endif

constexpr uint8_t kTwcrAck = _BV(TWINT) | _BV(TWEN) | _BV(TWEA) | _BV(TWIE);
constexpr uint8_t kTwcrRecover = _BV(TWINT) | _BV(TWSTO) | _BV(TWEN) | _BV(TWEA) | _BV(TWIE);

struct Ticks40 {
  uint32_t lo;
  uint8_t hi;
};

struct ReadyJob {
  char prefix[40];
  uint8_t target[20];
};

// CRC-8/0x07 lookup table (init 0x00, xorout 0x00, MSB-first).
const uint8_t crcTable[256] PROGMEM = {
  0x00, 0x07, 0x0E, 0x09, 0x1C, 0x1B, 0x12, 0x15, 0x38, 0x3F, 0x36, 0x31, 0x24, 0x23, 0x2A, 0x2D,
  0x70, 0x77, 0x7E, 0x79, 0x6C, 0x6B, 0x62, 0x65, 0x48, 0x4F, 0x46, 0x41, 0x54, 0x53, 0x5A, 0x5D,
  0xE0, 0xE7, 0xEE, 0xE9, 0xFC, 0xFB, 0xF2, 0xF5, 0xD8, 0xDF, 0xD6, 0xD1, 0xC4, 0xC3, 0xCA, 0xCD,
  0x90, 0x97, 0x9E, 0x99, 0x8C, 0x8B, 0x82, 0x85, 0xA8, 0xAF, 0xA6, 0xA1, 0xB4, 0xB3, 0xBA, 0xBD,
  0xC7, 0xC0, 0xC9, 0xCE, 0xDB, 0xDC, 0xD5, 0xD2, 0xFF, 0xF8, 0xF1, 0xF6, 0xE3, 0xE4, 0xED, 0xEA,
  0xB7, 0xB0, 0xB9, 0xBE, 0xAB, 0xAC, 0xA5, 0xA2, 0x8F, 0x88, 0x81, 0x86, 0x93, 0x94, 0x9D, 0x9A,
  0x27, 0x20, 0x29, 0x2E, 0x3B, 0x3C, 0x35, 0x32, 0x1F, 0x18, 0x11, 0x16, 0x03, 0x04, 0x0D, 0x0A,
  0x57, 0x50, 0x59, 0x5E, 0x4B, 0x4C, 0x45, 0x42, 0x6F, 0x68, 0x61, 0x66, 0x73, 0x74, 0x7D, 0x7A,
  0x89, 0x8E, 0x87, 0x80, 0x95, 0x92, 0x9B, 0x9C, 0xB1, 0xB6, 0xBF, 0xB8, 0xAD, 0xAA, 0xA3, 0xA4,
  0xF9, 0xFE, 0xF7, 0xF0, 0xE5, 0xE2, 0xEB, 0xEC, 0xC1, 0xC6, 0xCF, 0xC8, 0xDD, 0xDA, 0xD3, 0xD4,
  0x69, 0x6E, 0x67, 0x60, 0x75, 0x72, 0x7B, 0x7C, 0x51, 0x56, 0x5F, 0x58, 0x4D, 0x4A, 0x43, 0x44,
  0x19, 0x1E, 0x17, 0x10, 0x05, 0x02, 0x0B, 0x0C, 0x21, 0x26, 0x2F, 0x28, 0x3D, 0x3A, 0x33, 0x34,
  0x4E, 0x49, 0x40, 0x47, 0x52, 0x55, 0x5C, 0x5B, 0x76, 0x71, 0x78, 0x7F, 0x6A, 0x6D, 0x64, 0x63,
  0x3E, 0x39, 0x30, 0x37, 0x22, 0x25, 0x2C, 0x2B, 0x06, 0x01, 0x08, 0x0F, 0x1A, 0x1D, 0x14, 0x13,
  0xAE, 0xA9, 0xA0, 0xA7, 0xB2, 0xB5, 0xBC, 0xBB, 0x96, 0x91, 0x98, 0x9F, 0x8A, 0x8D, 0x84, 0x83,
  0xDE, 0xD9, 0xD0, 0xD7, 0xC2, 0xC5, 0xCC, 0xCB, 0xE6, 0xE1, 0xE8, 0xEF, 0xFA, 0xFD, 0xF4, 0xF3
};

const DeviceInfo deviceInfo PROGMEM = {
  {SIGNATURE_0, SIGNATURE_1, SIGNATURE_2},
  {uint8_t(F_CPU), uint8_t(F_CPU >> 8), uint8_t(F_CPU >> 16), uint8_t(F_CPU >> 24)},
  {WorkerVersion::major, WorkerVersion::minor, WorkerVersion::patch},
  version,
  // The ATmega328P simulator must keep the ordinary AVR identity.
  uint8_t(capDeviceInfo | (HYDRA_LGT_TARGET ? capLgt8f328p : 0))
};

inline uint8_t readProgByte(const uint8_t *flashAddr) {
#if HYDRA_LGT_TARGET
  uint8_t value;
  const uint16_t mapped = uint16_t(uintptr_t(flashAddr)) + 0x4000U;
  asm("ld %0, %a1" : "=r"(value) : "e"(mapped));
  return value;
#else
  return pgm_read_byte(flashAddr);
#endif
}

inline uint8_t fastCrcByte(uint8_t crc, uint8_t data) {
  return readProgByte(crcTable + uint8_t(crc ^ data));
}

uint8_t fastCrc(const uint8_t *p, uint8_t len) {
  uint8_t c = 0;
  while (len--) c = fastCrcByte(c, *p++);
  return c;
}

// 24-bit software upper counter extending 16-bit Timer1 to 40 bits.
volatile uint8_t t1Ovf0, t1Ovf1, t1Ovf2;

// Active wire & worker state.
volatile uint8_t address;
volatile uint8_t state = Idle, nextAddress;
uint8_t statusPkt[packetSize];
volatile bool statusCrcValid, statusCrcBusy;

// Half-duplex I2C frame buffers.
uint8_t rx[28], tx[packetSize];
uint8_t rxCount, rxCrc, txIndex, txSize;
volatile bool infoPending;
bool txInfoMode, overflow;
volatile bool twiProgress;
bool resultDelivered;

// Non-destructive multi-frame upload staging (BEGIN + TAIL -> START commit).
volatile uint16_t stageId; // 0 = no upload in progress
uint16_t stageLimit;
bool haveTail;
uint16_t loadStartCoarse;
char pendingPrefix[40];

// Committed job & timing state.
ReadyJob readyJob;
volatile uint16_t jobLimit;
uint16_t miningLimit;
uint32_t startTicks32;
Ticks40 finTicks;
bool haveFinished;

// Status LED & bus timeout state (coarse Timer1 units, zero Timer0/millis usage).
volatile uint8_t ledSteps;
volatile uint16_t ledChangedCoarse;
uint16_t lastClockCoarse;

static_assert(infoSize <= sizeof(tx), "Device info must fit the existing TX buffer");

inline void setLedLevel(bool activeLevel) {
  const bool driveHigh = activeLevel != (LED_ACTIVE_LOW != 0);
  if (driveHigh) PORTB |= _BV(LED_PIN);
  else PORTB &= uint8_t(~_BV(LED_PIN));
}

inline void initLedPin() {
  setLedLevel(false);
  DDRB |= _BV(LED_PIN);
}

// Caller must hold interrupts disabled (cli / ISR / ATOMIC_BLOCK).
inline Ticks40 readTicks40Cli() {
  uint8_t lo = TCNT1L;
  uint8_t hi = TCNT1H;
  uint32_t ovf = uint32_t(t1Ovf0) | (uint32_t(t1Ovf1) << 8) | (uint32_t(t1Ovf2) << 16);
  if (TIFR1 & _BV(TOV1)) {
    lo = TCNT1L;
    hi = TCNT1H;
    ++ovf;
  }
  return {uint32_t(lo) | (uint32_t(hi) << 8) | (ovf << 16), uint8_t(ovf >> 16)};
}

// Caller must hold interrupts disabled. 1 unit = 256 Timer1 ticks.
inline uint16_t readCoarse16Cli() {
  (void)TCNT1L;
  uint8_t hi = TCNT1H;
  uint8_t ovfLo = t1Ovf0;
  if (TIFR1 & _BV(TOV1)) {
    (void)TCNT1L;
    hi = TCNT1H;
    ++ovfLo;
  }
  return uint16_t(hi) | (uint16_t(ovfLo) << 8);
}

// 40-bit tick delta divided by kTicksPerMs without pulling in 64-bit libgcc __udivdi3.
uint32_t measureIdleMs(const Ticks40 &since) {
  Ticks40 now;
  ATOMIC_BLOCK(ATOMIC_RESTORESTATE) { now = readTicks40Cli(); }
  uint32_t dLo = now.lo - since.lo;
  uint8_t dHi = uint8_t(now.hi - since.hi - (now.lo < since.lo ? 1U : 0U));
  uint16_t rem = 0;
  for (uint8_t bit = 0; bit < 40; ++bit) {
    rem = uint16_t((rem << 1) | (dHi >> 7));
    dHi = uint8_t((dHi << 1) | (dLo >> 31));
    dLo <<= 1;
    if (rem >= kTicksPerMs) {
      rem = uint16_t(rem - kTicksPerMs);
      dLo |= 1U;
    }
  }
  return dLo;
}

// Caller must hold interrupts disabled.
inline void setStateCli(uint8_t nextState) {
  state = nextState;
  GPIOR0 = nextState;
  statusPkt[3] = nextState;
  statusCrcValid = false;
  statusCrcBusy = false;
}

inline void discardLoadingCli() {
  stageId = 0;
  haveTail = false;
}

inline void resetRxCli() {
  rxCount = 0;
  rxCrc = 0;
  overflow = false;
  infoPending = false;
  txInfoMode = false;
  twiProgress = false;
  discardLoadingCli();
}

void refreshStatusCrc() {
  uint8_t localSnap[18];
  ATOMIC_BLOCK(ATOMIC_RESTORESTATE) {
    if (statusCrcValid) return;
    statusCrcBusy = true;
    memcpy(localSnap, statusPkt, 18);
  }
  const uint8_t computed = fastCrc(localSnap, 18);
  ATOMIC_BLOCK(ATOMIC_RESTORESTATE) {
    if (statusCrcBusy) {
      statusPkt[18] = computed;
      statusCrcBusy = false;
      statusCrcValid = true;
    }
  }
}

// Query EEPROM capacity portably across dbuezas/lgt8fx, legacy Larduino cores and AVR cores.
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

bool saveAddress(uint8_t value) {
  const uint16_t len = eepromCapacity();
  if (len < 4 || !assigned(value)) return false;
  updateEepromByte(len - 2, value);
  updateEepromByte(len - 1, uint8_t(~value));
  // Use logical E2PROM addresses. A failed write must not activate a new slot.
  return EEPROM.read(len - 2) == value && EEPROM.read(len - 1) == uint8_t(~value);
}

uint8_t loadAddress() {
#if WORKER_SLOT > 0
  const uint8_t selected = addressFor(WORKER_SLOT);
  return saveAddress(selected) ? selected : setupAddress;
#else
  const uint16_t len = eepromCapacity();
  if (len < 4) return setupAddress;
  const uint8_t stored = EEPROM.read(len - 2);
  const uint8_t check = EEPROM.read(len - 1);
  if (assigned(stored) && uint8_t(~stored) == check) return stored;
  const uint8_t legacy = EEPROM.read(0);
  if (!legacy || legacy > 12) return setupAddress;
  const uint8_t selected = addressFor(legacy);
  return saveAddress(selected) ? selected : setupAddress;
#endif
}

inline void enableTwiCli() {
  statusPkt[2] = address;
  statusCrcValid = false;
  statusCrcBusy = false;
#ifdef TWAMR
  TWAMR = 0;
#endif
  TWAR = uint8_t(address << 1);
  TWCR = kTwcrAck;
}

void serviceBusAndLed() {
  uint8_t stepAfter = 0;
  bool stepAdvanced = false;
  ATOMIC_BLOCK(ATOMIC_RESTORESTATE) {
    const uint16_t nowCoarse = readCoarse16Cli();

    // 1. Stalled SCL recovery (~100 ms low without TWI ISR progress).
    if ((PINC & _BV(PC5)) || twiProgress) {
      twiProgress = false;
      lastClockCoarse = nowCoarse;
    } else if (uint16_t(nowCoarse - lastClockCoarse) >= kCoarse100Ms) {
      TWCR = 0;
      resetRxCli();
      enableTwiCli();
      lastClockCoarse = nowCoarse;
    }

    // 2. Partial multi-frame upload expiration (~1.15 s without next frame).
    if (stageId && uint16_t(nowCoarse - loadStartCoarse) >= kCoarseUploadTimeout) {
      discardLoadingCli();
    }

    // 3. Non-blocking LED pulse sequencer (100 ms ON / 150 ms OFF).
    const uint8_t steps = ledSteps;
    if (steps) {
      const uint16_t wait = (steps & 1U) ? kCoarse100Ms : kCoarse150Ms;
      if (uint16_t(nowCoarse - ledChangedCoarse) >= wait) {
        stepAfter = uint8_t(steps - 1U);
        ledSteps = stepAfter;
        ledChangedCoarse = nowCoarse;
        stepAdvanced = true;
      }
    }
  }
  if (stepAdvanced) {
    setLedLevel((stepAfter & 1U) != 0U);
  }
}

// Executed inside ISR(TWI_vect) on STOP or repeated START.
void receiveFrameCli() {
  if (rxCount == 0) return; // Address-only bus probe.
  // A late continuation must not commit before the foreground timeout check.
  if (stageId && uint16_t(readCoarse16Cli() - loadStartCoarse) >= kCoarseUploadTimeout)
    discardLoadingCli();
  if (overflow || rxCrc != 0) {
    discardLoadingCli();
    return;
  }

  const uint8_t cmd = rx[0];
  if (cmd == GET_DEVICE_INFO) {
    if (rxCount == 2) infoPending = true;
    else discardLoadingCli();
    return;
  }

  if (cmd == SetAddress) {
    if (rxCount != 3) {
      discardLoadingCli();
      return;
    }
    // The foreground keeps the request pending through write and readback.
    // Reject conflicting assignments until it has finished.
#if WORKER_SLOT == 0
    if (address == setupAddress && !nextAddress && assigned(rx[1])) nextAddress = rx[1];
#endif
    return;
  }

  if (address == setupAddress) return;

  if (cmd == Begin) {
    if (rxCount != 28) {
      discardLoadingCli();
      return;
    }
    const uint16_t id = read16(rx + 1);
    const uint32_t limit = read32(rx + 3);
    if (!id || limit > maxNonce) {
      discardLoadingCli();
      return;
    }
    stageId = id;
    stageLimit = uint16_t(limit);
    haveTail = false;
    loadStartCoarse = readCoarse16Cli();
    memcpy(pendingPrefix, rx + 7, 20);
    return;
  }

  if (rxCount != 24 || !stageId || read16(rx + 1) != stageId) {
    discardLoadingCli();
    return;
  }

  if (cmd == Tail) {
    haveTail = true;
    loadStartCoarse = readCoarse16Cli();
    memcpy(pendingPrefix + 20, rx + 3, 20);
    return;
  }

  if (cmd == Start && haveTail) {
    // Single atomic commit point: active job / previous result remained intact until now.
    memcpy(readyJob.prefix, pendingPrefix, 40);
    memcpy(readyJob.target, rx + 3, 20);
    put16(statusPkt + 4, stageId);
    memset(statusPkt + 6, 0, 12); // Clear previous answer, computeUs and idleMs for the new ID.
    jobLimit = stageLimit;
    resultDelivered = false;
    discardLoadingCli();
    setStateCli(Ready);
    return;
  }

  discardLoadingCli();
}

// Executed inside ISR(TWI_vect) on SLA+R.
void snapshotCli() {
  if (infoPending) {
    infoPending = false;
    txInfoMode = true;
    const uint8_t *src = reinterpret_cast<const uint8_t *>(&deviceInfo);
    uint8_t c = 0;
    for (uint8_t i = 0; i < sizeof(DeviceInfo); ++i) {
      const uint8_t b = readProgByte(src + i);
      tx[i] = b;
      c = fastCrcByte(c, b);
    }
    tx[sizeof(DeviceInfo)] = c;
    txSize = infoSize;
    return;
  }

  txInfoMode = false;
  txSize = packetSize;

  if (stageId) {
    // Report Loading for the staged ID without disturbing the running job or finished result.
    tx[0] = magic;
    tx[1] = version;
    tx[2] = address;
    tx[3] = Loading;
    put16(tx + 4, stageId);
    memset(tx + 6, 0, 12);
    tx[18] = fastCrc(tx, 18);
    return;
  }

  if (!statusCrcValid) {
    statusPkt[18] = fastCrc(statusPkt, 18);
    statusCrcBusy = false;
    statusCrcValid = true;
  }
  memcpy(tx, statusPkt, packetSize);
}

} // namespace

ISR(TIMER1_OVF_vect) {
  if (++t1Ovf0 == 0) {
    if (++t1Ovf1 == 0) ++t1Ovf2;
  }
}

ISR(TWI_vect) {
  twiProgress = true;
  switch (TW_STATUS) {
    case TW_SR_SLA_ACK:
      infoPending = false;
      txInfoMode = false;
      rxCount = 0;
      rxCrc = 0;
      overflow = false;
      break;
    case TW_SR_DATA_ACK: {
      const uint8_t data = TWDR;
      rxCrc = fastCrcByte(rxCrc, data);
      if (rxCount < sizeof(rx)) rx[rxCount++] = data;
      else overflow = true;
      break;
    }
    case TW_SR_STOP:
      receiveFrameCli();
      break;
    case TW_ST_SLA_ACK:
      snapshotCli();
      txIndex = 1;
      TWDR = tx[0];
      break;
    case TW_ST_DATA_ACK:
      if (txIndex < txSize) {
        TWDR = tx[txIndex++];
      } else {
        txIndex = uint8_t(txSize + 1U);
        TWDR = 0xFF;
      }
      break;
    case TW_ST_DATA_NACK:
      if (!txInfoMode && txIndex == packetSize && tx[3] == Found && !resultDelivered) {
        resultDelivered = true;
        if (ledSteps == 0) {
          ledChangedCoarse = uint16_t(readCoarse16Cli() - kCoarse150Ms);
          ledSteps = 2;
        } else if (ledSteps < 60U) {
          ledSteps = uint8_t(ledSteps + 2U);
        }
      }
      break;
    case TW_BUS_ERROR:
      resetRxCli();
      TWCR = kTwcrRecover;
      return;
    case TW_NO_INFO:
      break;
    default:
      resetRxCli();
      break;
  }
  TWCR = kTwcrAck;
}

// LGT8fx 3.4.0 clears the reset watchdog in .init3. Its 32 kHz watchdog
// oscillator and timeout encodings differ from those of an ATmega328P.
static void configureWatchdog() {
#if !defined(HYDRA_HOST_TEST)
  wdt_reset();
  MCUSR &= uint8_t(~_BV(WDRF));
  #if !WDT_EN
    wdt_disable();
  #elif HYDRA_LGT_TARGET
    LGTWDT::begin(WTO_32KHZ);
    wdt_enable(WTO_4S);
  #else
    wdt_enable(WDTO_4S);
  #endif
#endif
}

void initWorker() {
  // The core applies F_DIV before setup(). Keep the selected divider.
  configureWatchdog();
  // Load saved address via lgt8fx E2PROM before reconfiguring timers.
  const uint8_t initialAddr = loadAddress();

  ATOMIC_BLOCK(ATOMIC_RESTORESTATE) {
    // Stop Arduino Timer0 (eliminates ~1,953 overflow IRQs/s at 32 MHz).
    TCCR0A = 0;
    TCCR0B = 0;
    TIMSK0 = 0;
#ifdef TIFR0
    TIFR0 = _BV(TOV0);
#endif

    // Quiet unused analog blocks while keeping Flash/E2PCTL, TWI and Timer1 powered.
#ifdef ADCSRA
    ADCSRA = 0;
#endif
#ifdef ACSR
    ACSR |= _BV(ACD);
#endif

    // Start 16-bit Timer1 free-running at F_CPU / 64 with software 24-bit overflow extension.
    TCCR1A = 0;
    TCCR1B = 0;
    TCNT1H = 0;
    TCNT1L = 0;
    t1Ovf0 = 0;
    t1Ovf1 = 0;
    t1Ovf2 = 0;
    TIFR1 = _BV(TOV1);
    TIMSK1 = _BV(TOIE1);
    TCCR1B = _BV(CS11) | _BV(CS10);

    address = initialAddr;
    memset(statusPkt, 0, sizeof(statusPkt));
    statusPkt[0] = magic;
    statusPkt[1] = version;
    statusPkt[2] = initialAddr;
    setStateCli(Idle);

    initLedPin();
    const uint16_t nowCoarse = readCoarse16Cli();
    lastClockCoarse = nowCoarse;
    ledChangedCoarse = uint16_t(nowCoarse - kCoarse150Ms);
    ledSteps = 4; // Two startup flashes (100 ms ON / 150 ms OFF).

    // Release internal pull-ups on SDA (PC4) and SCL (PC5) before enabling hardware TWI.
    DDRC &= uint8_t(~(_BV(PC4) | _BV(PC5)));
    PORTC &= uint8_t(~(_BV(PC4) | _BV(PC5)));
    enableTwiCli();
  }

  refreshStatusCrc();
  serviceBusAndLed();
}

void serviceWorker() {
#if !defined(HYDRA_HOST_TEST)
  wdt_reset();
#endif
  serviceBusAndLed();

  const uint8_t selected = nextAddress;
  if (selected) {
    const bool saved = saveAddress(selected);
    ATOMIC_BLOCK(ATOMIC_RESTORESTATE) {
      if (saved) {
        address = selected;
        enableTwiCli();
      }
      nextAddress = 0;
    }
    if (saved) refreshStatusCrc();
  }

  if (state == Ready) {
    const uint32_t idle = haveFinished ? measureIdleMs(finTicks) : 0;
    bool acquired = false;
    ATOMIC_BLOCK(ATOMIC_RESTORESTATE) {
      if (state == Ready) {
        memcpy(ducoW, readyJob.prefix, 40);
        memcpy(reinterpret_cast<uint8_t *>(ducoW) + 40, readyJob.target, 20);
        miningLimit = jobLimit;
        put32(statusPkt + 14, idle);
        haveFinished = false;
        setStateCli(Mining);
        startTicks32 = readTicks40Cli().lo;
        acquired = true;
      }
    }
    if (!acquired) return;
    refreshStatusCrc();
    if (GPIOR0 != Mining) return;
    hydraPrepareJob();
  }

  if (state != Mining) return;

  const uint8_t verdict = hydraMineBatch(miningLimit);
  if (!verdict) return;

  const uint16_t solvedNonce = ducoCurCand;
  bool published = false;
  ATOMIC_BLOCK(ATOMIC_RESTORESTATE) {
    if (state == Mining) {
      const Ticks40 fin = readTicks40Cli();
      uint32_t us = uint32_t(fin.lo - startTicks32) << kTickShiftUs;
      if (!us) us = 1U;
      finTicks = fin;
      haveFinished = true;
      put32(statusPkt + 6, solvedNonce);
      put32(statusPkt + 10, us);
      setStateCli(verdict == 1U ? Found : Exhausted);
      published = true;
    }
  }
  if (published) refreshStatusCrc();
}
