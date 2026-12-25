#pragma once
#include <stdint.h>

// Decade-invariant constants collapsing SHA-1 rounds 10..15 and pre-folding
// six additional invariant W[t] + K_t words for 5-digit nonces (10000..65500).
// Naturally 4-byte aligned (52 B) across AVR and 32/64-bit toolchains.
struct Decade5Base {
  uint32_t r14Const;     // +0  (r2..r5):   D13 + K0 (job-invariant)
  uint32_t r13Const;     // +4  (r6..r9):   (Ch(A12_0, C13, D13) & 0x00ffffff) + E13 + K0
  uint32_t a13Base;      // +8  (r10..r13): r12Const + ROL5(a12Zero & 0x00ffffff)
  uint32_t c14Base;      // +12 (r14..r17): ROR2(a12Zero & 0x00ffffff) (bits 22..29 zero)
  uint32_t c13;          // +16 (r18..r21): ROR2(A11)
  uint8_t a12Hi;         // +20:            MSB of a12Zero (for 2-cycle MUL R11..12 collapse)
  uint8_t c13XorD13Hi;   // +21:            MSB of (C13 ^ D13)
  uint8_t d13Hi;         // +22:            MSB of D13 (job-invariant)
  uint8_t reservedPad;   // +23:            Alignment pad so r15Const sits at +24
  uint32_t r15Const;     // +24:            C13 + 360 + K0
  uint32_t wkd5[6];      // +28:            W18+K0, W21+K1, W24+K1, W26+K1, W29+K1, W32+K1
};
static_assert(sizeof(Decade5Base) == 52, "Decade5Base ASM wire layout");

// Single static job state addressed with compile-time immediates in sha1_rounds.S.
struct DucoHashJob {
  uint32_t words[80];      // +0   (W16, W17, W20, W23 permanently hold W[t] + K_t)
  uint32_t round12Base[5]; // +320 (Job constants collapsing rounds 0..11 setup)
  Decade5Base decade5;     // +340 (Cached 5-digit decade state in SRAM)
  uint32_t requiredA76;    // +392 (Target E80 rotated left by 2)
  uint32_t r11Base5;       // +396 (round12Base[3] + 0x30800000UL)
  uint32_t c12XorD12;      // +400 (round12Base[0] ^ round12Base[1])
  uint32_t d12PlusK0;      // +404 (round12Base[1] + 0x5a827999UL)
  uint32_t target[5];      // +408
  char lastDigits[5];      // +428
  uint8_t lastLength;      // +433
};

extern "C" DucoHashJob ducoJob;

// Returns the unit/tens digit at step k (0..9) along the 1-bit Gray path (2-cycle SRAM read).
uint8_t grayDigitAt(bool reverse, uint8_t step);

void prepareHash(DucoHashJob &job, const char *prefix, const uint8_t *target);

// Full check for arbitrary decimal candidates (partial tail or 32-bit filter fallback).
bool matchesNonce(DucoHashJob &job, const char *digits, uint8_t length);

// Fused 10-nonce serpentine Gray decade search (1..5 digits).
// digits[0..length-2] holds the decade prefix; digits[length-1] is updated internally.
// On return true, hitUnit receives the winning unit digit (0..9).
bool searchDecade(DucoHashJob &job, char *digits, uint8_t length,
                  bool reverseUnits, uint8_t &hitUnit);
