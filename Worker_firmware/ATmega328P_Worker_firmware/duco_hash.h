#pragma once
#include <stdint.h>

// Reused until the next job. Input prefix is exactly 40 ASCII bytes.
struct DucoHashJob {
  uint32_t words[80];  // W0..W75 are kept between candidates; W76..W79 are filled on demand.
  char lastDigits[5];
  uint8_t lastLength;
  uint32_t round10State[5];
  uint32_t target[5];
  uint32_t requiredA76;
};

void prepareHash(DucoHashJob &job, const char *prefix, const uint8_t *target);
// digits holds the decimal candidate (1..5 characters over the protocol range).
bool matchesNonce(DucoHashJob &job, const char *digits, uint8_t length);
