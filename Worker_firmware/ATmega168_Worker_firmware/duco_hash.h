#pragma once
#include <stdint.h>

// Reused until the next job. Input prefix is exactly 40 ASCII bytes.
struct DucoHashJob {
  uint32_t scheduleSeeds[10]; // Invariant terms for W16..W25.
  uint32_t afterPrefix[5];
  uint32_t target[5];
  uint32_t requiredA76;
};

void prepareHash(DucoHashJob &job, const char *prefix, const uint8_t *target);
// digits holds the decimal candidate (1..5 characters over the protocol range).
bool matchesNonce(const DucoHashJob &job, const char *digits, uint8_t length);
