#include "I2cMaster.h"
#include "DeviceSettings.h"

namespace I2cMaster {
namespace {
static_assert(I2C_HZ > 0, "I2C_HZ must be positive");
constexpr uint32_t halfPeriodUs = (500000UL + I2C_HZ - 1) / I2C_HZ;
constexpr uint32_t clockStretchUs = 3000;
// Overall transaction limit in addition to the timeout for each edge.
constexpr uint32_t frameMarginUs = 20000;
void waitHalfPeriod() { delayMicroseconds(halfPeriodUs); }
void releasePin(uint8_t pin) { pinMode(pin, INPUT_PULLUP); }
void pullLow(uint8_t pin) { pinMode(pin, OUTPUT_OPEN_DRAIN); }  // Latch preset to LOW.
void releaseBus() { releasePin(deviceSettings.sdaPin); releasePin(deviceSettings.sclPin); }

struct BusTransaction {
  uint32_t startTime, budgetUs;

  BusError raiseClock() const {
    releasePin(deviceSettings.sclPin);
    const uint32_t edgeStart = micros();
    while (digitalRead(deviceSettings.sclPin) == LOW) {
      const uint32_t nowMs = micros();
      if (nowMs - edgeStart >= clockStretchUs) return BusError::ClockTimeout;
      if (nowMs - startTime >= budgetUs) return BusError::FrameTimeout;
      delayMicroseconds(2);
    }
    return micros() - startTime >= budgetUs ? BusError::FrameTimeout : BusError::None;
  }

  BusError clockDataBit(bool releaseData, bool &sampledBit) const {
    if (releaseData) releasePin(deviceSettings.sdaPin); else pullLow(deviceSettings.sdaPin);
    waitHalfPeriod();
    const BusError error = raiseClock();
    if (error != BusError::None) return error;
    waitHalfPeriod();
    sampledBit = digitalRead(deviceSettings.sdaPin) != LOW;
    pullLow(deviceSettings.sclPin);
    return BusError::None;
  }

  BusError sendByte(uint8_t fieldValue, BusError nackError) const {
    bool lineHigh;
    for (uint8_t bitMask = 0x80; bitMask; bitMask >>= 1) {
      const BusError error = clockDataBit((fieldValue & bitMask) != 0, lineHigh);
      if (error != BusError::None) return error;
    }
    const BusError error = clockDataBit(true, lineHigh);
    if (error != BusError::None) return error;
    return lineHigh ? nackError : BusError::None;
  }

  BusError receiveByte(uint8_t &fieldValue, bool lastIndex) const {
    bool lineHigh;
    fieldValue = 0;
    for (uint8_t i = 0; i < 8; ++i) {
      const BusError error = clockDataBit(true, lineHigh);
      if (error != BusError::None) return error;
      fieldValue = (fieldValue << 1) | uint8_t(lineHigh);
    }
    return clockDataBit(lastIndex, lineHigh); // Send a NACK on the final read byte.
  }

  BusError finishTransfer() const {
    pullLow(deviceSettings.sdaPin);
    waitHalfPeriod();
    const BusError error = raiseClock();
    if (error != BusError::None) return error;
    waitHalfPeriod();
    releasePin(deviceSettings.sdaPin);
    waitHalfPeriod();
    return lowLines() ? BusError::StopFailed : BusError::None;
  }
};

TransferResult transferBytes(uint8_t deviceAddress, const uint8_t *tx, uint8_t *rx, uint8_t byteLength) {
  yield(); // The bus is idle between transactions.
  BusTransaction t{micros(), frameMarginUs + (uint32_t(byteLength) + 1) * 20 * halfPeriodUs};
  releaseBus();
  BusError error = t.raiseClock();
  if (error != BusError::None) return {error, 0};
  waitHalfPeriod();
  if (lowLines()) return {BusError::BusBusy, 0};
  pullLow(deviceSettings.sdaPin); // START while SCL is high.
  waitHalfPeriod();
  pullLow(deviceSettings.sclPin);
  error = t.sendByte((deviceAddress << 1) | (rx != nullptr), BusError::AddressNack);
  uint8_t transferred = 0;
  while (error == BusError::None && transferred < byteLength) {
    if (rx) error = t.receiveByte(rx[transferred], transferred + 1 == byteLength);
    else error = t.sendByte(tx[transferred], BusError::DataNack);
    if (error == BusError::None) ++transferred;
  }
  if (error == BusError::None || error == BusError::AddressNack || error == BusError::DataNack) {
    const BusError stopCondition = t.finishTransfer();
    if (stopCondition != BusError::None) error = stopCondition;
  }
  releaseBus(); // Release the lines even on a mid-byte timeout. Never drive them high.
  return {error, transferred};
}
} // namespace

void beginBus() {
  releaseBus();
  digitalWrite(deviceSettings.sdaPin, LOW);
  digitalWrite(deviceSettings.sclPin, LOW);
}

uint8_t lowLines() {
  return (digitalRead(deviceSettings.sdaPin) == LOW ? 1 : 0) | (digitalRead(deviceSettings.sclPin) == LOW ? 2 : 0);
}

uint8_t recoverBus() {
  beginBus(); // Release any outputs the controller left active.
  BusTransaction t{micros(), frameMarginUs + 25 * halfPeriodUs};
  if (t.raiseClock() != BusError::None) return lowLines();
  waitHalfPeriod();
  if (digitalRead(deviceSettings.sdaPin) != LOW) return lowLines();
  // On a single-controller bus, an interrupted receiver may need the remaining clocks.
  for (uint8_t i = 0; i < 9 && digitalRead(deviceSettings.sdaPin) == LOW; ++i) {
    pullLow(deviceSettings.sclPin); waitHalfPeriod();
    if (t.raiseClock() != BusError::None) { releaseBus(); return lowLines(); }
    waitHalfPeriod();
  }
  if (digitalRead(deviceSettings.sdaPin) != LOW) {
    pullLow(deviceSettings.sclPin); waitHalfPeriod();
    t.finishTransfer();
  }
  releaseBus();
  return lowLines();
}
TransferResult writeBytes(uint8_t deviceAddress, const uint8_t *payloadData, uint8_t byteLength) {
  return transferBytes(deviceAddress, payloadData, nullptr, byteLength);
}
TransferResult readBytes(uint8_t deviceAddress, uint8_t *payloadData, uint8_t byteLength) {
  return transferBytes(deviceAddress, nullptr, payloadData, byteLength);
}
const char *describeError(BusError busError) {
  switch (busError) {
    case BusError::None: return "OK";
    case BusError::AddressNack: return "Address NACK";
    case BusError::DataNack: return "Data NACK";
    case BusError::BusBusy: return "Bus busy before START";
    case BusError::ClockTimeout: return "SCL timeout";
    case BusError::FrameTimeout: return "Frame timeout";
    case BusError::StopFailed: return "Bus still busy after STOP";
  }
  return "I2C error";
}
} // namespace I2cMaster
