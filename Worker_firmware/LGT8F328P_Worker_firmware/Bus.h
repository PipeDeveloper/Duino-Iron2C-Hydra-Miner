#ifndef DUCO_I2C_BUS_H
#define DUCO_I2C_BUS_H
#include <stdint.h>
#include <string.h>

namespace Bus {
constexpr uint8_t first = 0x10, count = 36, setupAddress = 0x30;
constexpr uint8_t magic = 0xD8, version = 1, packetSize = 19;
enum Command : uint8_t { Begin = 1, Tail, Start, SetAddress, GET_DEVICE_INFO = 0x05 };
// GET_DEVICE_INFO writes the opcode and its CRC-8, then reads this payload
// and one CRC byte. All CRCs use poly 0x07, init/xorout 0, no reflection.
struct DeviceInfo {
  uint8_t signature[3];    // SIGNATURE_0, SIGNATURE_1, SIGNATURE_2
  uint8_t clockHz[4];      // F_CPU, least significant byte first
  uint8_t firmware[3];     // major, minor, patch
  uint8_t protocol;
  uint8_t capabilities;
};
static_assert(sizeof(DeviceInfo) == 12, "Device info wire layout");
constexpr uint8_t infoSize = sizeof(DeviceInfo) + 1;
// GET_DEVICE_INFO byte 11 is a bit mask. Bits 2 through 7 are reserved.
constexpr uint8_t capDeviceInfo = 0x01;
constexpr uint8_t capLgt8f328p = 0x02; // LGT8F328P build with the ATmega328P signature.
enum State : uint8_t { Idle, Loading, Ready, Mining, Found, Exhausted };
constexpr uint32_t maxNonce = 65500; // Limit used by the reference AVR miner.
static_assert(infoSize == 13 && packetSize == 19, "Hydra I2C v1 wire packet sizes");
static_assert(maxNonce == 65500, "Reference AVR nonce limit");

inline uint16_t read16(const uint8_t *p) { return p[0] | (uint16_t(p[1]) << 8); }
inline uint32_t read32(const uint8_t *p) { return read16(p) | (uint32_t(read16(p + 2)) << 16); }
inline void put16(uint8_t *p, uint16_t n) { p[0] = uint8_t(n); p[1] = uint8_t(n >> 8); }
inline void put32(uint8_t *p, uint32_t n) { put16(p, uint16_t(n)); put16(p + 2, uint16_t(n >> 16)); }
inline uint8_t crcByte(uint8_t crc, uint8_t value) {
  crc ^= value;
  for (uint8_t bit = 0; bit < 8; ++bit) crc = (crc & 0x80) ? uint8_t((crc << 1) ^ 7) : uint8_t(crc << 1);
  return crc;
}
inline uint8_t crc(const uint8_t *p, uint8_t len) {
  uint8_t value = 0;
  while (len--) value = crcByte(value, *p++);
  return value;
}
// Slots are one-based. Keep 0x30 free for every unassigned worker.
constexpr uint8_t addressFor(uint8_t slot) {
  return uint8_t(first + slot - 1 + (slot > setupAddress - first ? 1 : 0));
}
constexpr bool assigned(uint8_t address) {
  return address >= first && address <= addressFor(count) && address != setupAddress;
}
constexpr uint8_t slotFor(uint8_t address) {
  return uint8_t(address - first + 1 - (address > setupAddress ? 1 : 0));
}
static_assert(addressFor(1) == first && addressFor(32) == 0x2F &&
              addressFor(33) == 0x31 && addressFor(count) == 0x34, "Slot map");
static_assert(slotFor(first) == 1 && slotFor(0x2F) == 32 &&
              slotFor(0x31) == 33 && slotFor(0x34) == count, "Reverse slot map");
static_assert(assigned(first) && assigned(0x2F) && !assigned(setupAddress) &&
              assigned(0x31) && assigned(0x34) && !assigned(first - 1) &&
              !assigned(addressFor(count) + 1), "Assigned address bounds");
}
#endif
