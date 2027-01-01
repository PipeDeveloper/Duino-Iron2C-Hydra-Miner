#pragma once
#include <Arduino.h>
#include "Bus.h"

// All entries have manufacturer byte 0x1E. The two remaining bytes and
// printable label are in flash; a worker keeps only the table index in RAM.
namespace AvrCatalog {
struct Entry { uint8_t family, part; char label[16]; };
constexpr uint8_t unknown = 0xFE, unqueried = 0xFF;
// LGT8F328P and ATmega328P share 1E 95 0F. Keep the LGT entry first so
// unmarked 16 MHz workers can skip it and match the ordinary AVR entry.
constexpr uint8_t lgtProfile = 0;
static const Entry entries[] PROGMEM = {
  {0x95,0x0F,"LGT8F328P"},
  {0x93,0x07,"ATmega8/8A"},     {0x94,0x03,"ATmega16/16A"},
  {0x95,0x02,"ATmega32/32A"},   {0x92,0x05,"ATmega48/48A"},
  {0x92,0x0A,"ATmega48P/PA"},   {0x92,0x10,"ATmega48PB"},
  {0x93,0x0A,"ATmega88/88A"},   {0x93,0x0F,"ATmega88P/PA"},
  {0x93,0x16,"ATmega88PB"},     {0x94,0x06,"ATmega168/168A"},
  {0x94,0x0B,"ATmega168P/PA"},  {0x94,0x15,"ATmega168PB"},
  {0x95,0x14,"ATmega328"},      {0x95,0x0F,"ATmega328P"},
  {0x95,0x16,"ATmega328PB"},    {0x97,0x02,"ATmega128/128A"},
  {0x98,0x01,"ATmega2560"},     {0x91,0x08,"ATtiny25"},
  {0x92,0x06,"ATtiny45"},       {0x93,0x0B,"ATtiny85"},
  {0x91,0x0B,"ATtiny24/24A"},   {0x92,0x07,"ATtiny44/44A"},
  {0x93,0x0C,"ATtiny84/84A"}
};
constexpr size_t count = sizeof(entries) / sizeof(entries[0]);
static_assert(count < unknown, "Reserve the two cache sentinel values");
inline uint8_t lookup(const Bus::DeviceInfo &info) {
  const uint8_t *signature = info.signature;
  if (signature[0] == 0x1E) {
    // The table still checks both remaining signature bytes. Older LGT
    // firmware only distinguishes itself by reporting a 32 MHz clock.
    constexpr uint8_t lgtBits = Bus::capDeviceInfo | Bus::capLgt8f328p;
    const bool markedLgt = (info.capabilities & lgtBits) == lgtBits;
    const bool useLgt = markedLgt || Bus::read32(info.clockHz) == 32000000UL;
    const uint8_t start = useLgt ? lgtProfile : lgtProfile + 1;
    for (uint8_t i = start; i < count; ++i)
      if (pgm_read_byte(&entries[i].family) == signature[1] &&
          pgm_read_byte(&entries[i].part) == signature[2]) return i;
  }
  return unknown;
}
}
