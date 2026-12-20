#pragma once
#include <Arduino.h>

namespace I2cMaster {
enum class BusError : uint8_t { None, AddressNack, DataNack, BusBusy, ClockTimeout, FrameTimeout, StopFailed };
struct TransferResult {
  BusError busError;
  uint8_t bytes;  // Bytes acknowledged on write or fully received on read.
  bool ok() const { return busError == BusError::None; }
};
void beginBus();
uint8_t lowLines();  // bit 0 = SDA, bit 1 = SCL
uint8_t recoverBus();
TransferResult writeBytes(uint8_t deviceAddress, const uint8_t *payloadData, uint8_t byteLength);
TransferResult readBytes(uint8_t deviceAddress, uint8_t *payloadData, uint8_t byteLength);
const char *describeError(BusError busError);
}
