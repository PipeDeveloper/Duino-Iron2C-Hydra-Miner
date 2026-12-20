#pragma once
#include <Arduino.h>
#include "I2cMaster.h"
#include "Bus.h"

inline const char *lineFault(uint8_t mask) {
  return mask == 1 ? "SDA low" : mask == 2 ? "SCL low" : "SDA and SCL low";
}
struct Status {
  uint8_t state;
  uint16_t id;
  uint32_t nonce, us, idle;
};
inline bool readStatus(uint8_t addr, Status &s, const char **reasonText = nullptr) {
  uint8_t b[Bus::packetSize];
  const auto isRead = I2cMaster::readBytes(addr, b, sizeof(b));
  if (!isRead.ok()) {
    if (reasonText && isRead.busError != I2cMaster::BusError::AddressNack) *reasonText = I2cMaster::describeError(isRead.busError);
    return false;
  }
  if (b[0] != Bus::magic || b[1] != Bus::version || b[2] != addr ||
      b[3] > Bus::Exhausted || b[18] != Bus::crc(b, 18)) {
    if (reasonText) *reasonText = "Invalid status packet";
    return false;
  }
  s = {b[3], Bus::read16(b + 4), Bus::read32(b + 6), Bus::read32(b + 10), Bus::read32(b + 14)};
  return true;
}

// One write/read attempt per presence session, separate from job retries.
inline bool readDeviceInfo(uint8_t addr, Bus::DeviceInfo &info) {
  const uint8_t command = Bus::GET_DEVICE_INFO;
  const uint8_t request[] = {command, Bus::crcByte(0, command)};
  const auto sent = I2cMaster::writeBytes(addr, request, sizeof(request));
  if (!sent.ok() || sent.bytes != sizeof(request)) return false;
  uint8_t reply[Bus::infoSize];
  const auto got = I2cMaster::readBytes(addr, reply, sizeof(reply));
  if (!got.ok() || got.bytes != sizeof(reply)) return false;
  // Older workers ignore opcode 5 and send their usual 19-byte status.
  // Reject its prefix even if the truncated status accidentally passes CRC.
  if (reply[0] == Bus::magic && reply[1] == Bus::version && reply[2] == addr) return false;
  if (reply[offsetof(Bus::DeviceInfo, protocol)] != Bus::version ||
      Bus::crc(reply, sizeof(info)) != reply[sizeof(info)]) return false;
  memcpy(&info, reply, sizeof(info));
  return true;
}

struct FrameWrite {
  uint8_t command, size, attempts;
  I2cMaster::TransferResult result;
  bool ok() const { return result.ok(); }
};
inline FrameWrite writeFrame(uint8_t addr, uint8_t *b, uint8_t used) {
  b[used] = Bus::crc(b, used);
  FrameWrite r{b[0], uint8_t(used + 1), 0, {}};
  do {
    ++r.attempts;
    r.result = I2cMaster::writeBytes(addr, b, r.size);
    // Only an address NACK proves that no data was accepted.
    if (r.result.busError != I2cMaster::BusError::AddressNack || r.attempts == 3 || b[0] == Bus::SetAddress) break;
    delayMicroseconds(r.attempts == 1 ? 1000 : 2500);
  } while (true);
  return r;
}
inline FrameWrite deliver(uint8_t addr, uint16_t id, const char *prefix, const uint8_t *target, uint32_t limit) {
  uint8_t b[28];
  b[0] = Bus::Begin; Bus::put16(b + 1, id); Bus::put32(b + 3, limit);
  memcpy(b + 7, prefix, 20);
  FrameWrite r = writeFrame(addr, b, 27);
  if (!r.ok()) return r;
  delayMicroseconds(1000); // Allow the AVR to process the previous STOP.
  b[0] = Bus::Tail; memcpy(b + 3, prefix + 20, 20);
  r = writeFrame(addr, b, 23);
  if (!r.ok()) return r;
  delayMicroseconds(1000);
  b[0] = Bus::Start; memcpy(b + 3, target, 20);
  return writeFrame(addr, b, 23);
}
inline void formatWriteError(const FrameWrite &r, char *text, size_t capacity) {
  const char *stage = r.command == Bus::Begin ? "BEGIN" : r.command == Bus::Tail ? "TAIL" : "START";
  snprintf(text, capacity, "%s: %s (ACK=%u/%u bytes, attempts=%u)",
           stage, I2cMaster::describeError(r.result.busError), r.result.bytes, r.size, r.attempts);
}
