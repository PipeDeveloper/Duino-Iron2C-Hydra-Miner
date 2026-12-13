#include "duco_hash.h"
#include "Bus.h"
#include <string.h>
#include <avr/pgmspace.h>

namespace {
static_assert(Bus::maxNonce < 100000, "Review the single-block decimal suffix");
const uint32_t initial[5] PROGMEM = {
  0x67452301UL, 0xefcdab89UL, 0x98badcfeUL, 0x10325476UL, 0xc3d2e1f0UL
};

inline uint32_t bigEndian(const uint8_t *p) {
  return (uint32_t(p[0]) << 24) | (uint32_t(p[1]) << 16) |
         (uint32_t(p[2]) << 8) | uint32_t(p[3]);
}

// Shift a four-register AVR word through carry. Feed each discarded low bit
// back into the high byte. The short repeat count is fixed at assembly time.
template<uint8_t count>
inline __attribute__((always_inline)) uint32_t rotateRight(uint32_t value) {
  uint8_t low;
  asm("mov %[low], %A[value]\n\t"
      ".rept %c[count]\n\t"
      "lsr %[low]\n\t"
      "ror %D[value]\n\t"
      "ror %C[value]\n\t"
      "ror %B[value]\n\t"
      "ror %A[value]\n\t"
      ".endr"
      : [low] "=&r" (low), [value] "+r" (value)
      : [count] "n" (count)
      : "cc");
  return value;
}

inline __attribute__((always_inline)) uint32_t rotateLeft5(uint32_t value) {
  // Rotate a whole byte left and three bits right.
  return rotateRight<3>((value << 8) | (value >> 24));
}

// Each expansion replaces the oldest 16 words in place. Constant indices keep
// the AVR from repeatedly calculating byte offsets for 32-bit array accesses.
template<uint8_t slot>
inline __attribute__((always_inline)) void expandWord(uint32_t *w) {
  const uint32_t x = w[(slot + 13) & 15] ^ w[(slot + 8) & 15] ^
                     w[(slot + 2) & 15] ^ w[slot];
  w[slot] = (x << 1) | (x >> 31);
}

template<uint8_t first>
inline __attribute__((always_inline)) void expandFour(uint32_t *w) {
  expandWord<first>(w);
  expandWord<first + 1>(w);
  expandWord<first + 2>(w);
  expandWord<first + 3>(w);
}

__attribute__((noinline)) void expandFirstTwelve(uint32_t *w) {
  expandFour<0>(w);
  expandFour<4>(w);
  expandFour<8>(w);
}

__attribute__((noinline)) void expandLastFour(uint32_t *w) {
  expandFour<12>(w);
}

enum class Function : uint8_t { Choose, Parity, Majority };

// One small loop for each Boolean function. Both parity phases share a
// loop and receive their own constant. Keep call sites from cloning the loops.
template<Function function>
__attribute__((noinline, noclone)) void compress(uint32_t *state, const uint32_t *word,
                                                 uint8_t count, uint32_t k) {
  uint32_t a = state[0], b = state[1], c = state[2], d = state[3], e = state[4];
  do {
    uint32_t f;
    if (function == Function::Choose) f = d ^ (b & (c ^ d));
    else if (function == Function::Majority) f = (b & c) | (d & (b | c));
    else f = b ^ c ^ d;
    const uint32_t next = rotateLeft5(a) + f + e + *word++ + k;
    e = d;
    d = c;
    c = rotateRight<2>(b);
    b = a;
    a = next;
  } while (--count);
  state[0] = a;
  state[1] = b;
  state[2] = c;
  state[3] = d;
  state[4] = e;
}

constexpr uint32_t k0 = 0x5a827999UL, k1 = 0x6ed9eba1UL;
constexpr uint32_t k2 = 0x8f1bbcdcUL, k3 = 0xca62c1d6UL;
} // namespace

void prepareHash(DucoHashJob &job, const char *prefix, const uint8_t *target) {
  for (uint8_t i = 0; i < 10; ++i)
    job.prefixWords[i] = bigEndian(reinterpret_cast<const uint8_t *>(prefix) + 4 * i);
  for (uint8_t i = 0; i < 5; ++i) {
    const uint32_t iv = pgm_read_dword(initial + i);
    job.afterPrefix[i] = iv;
    job.target[i] = bigEndian(target + 4 * i) - iv;
  }
  compress<Function::Choose>(job.afterPrefix, job.prefixWords, 10, k0);
  // E after 80 rounds is ROR2(A after 76 rounds), before feed-forward.
  job.requiredA76 = (job.target[4] << 2) | (job.target[4] >> 30);
}

bool matchesNonce(const DucoHashJob &job, const char *digits, uint8_t length) {
  static uint32_t w[16]; // Owned by the main loop. The TWI ISR uses separate buffers.
  memcpy(w, job.prefixWords, sizeof(job.prefixWords));
  uint8_t suffix[8] = {};
  memcpy(suffix, digits, length);
  suffix[length] = 0x80;
  w[10] = bigEndian(suffix);
  w[11] = bigEndian(suffix + 4);
  w[12] = w[13] = w[14] = 0;
  w[15] = (40U + length) * 8U;

  uint32_t state[5];
  memcpy(state, job.afterPrefix, sizeof(state));
  compress<Function::Choose>(state, w + 10, 6, k0);    // 10..15

  expandFirstTwelve(w);
  expandLastFour(w);
  compress<Function::Choose>(state, w, 4, k0);         // 16..19
  compress<Function::Parity>(state, w + 4, 12, k1);    // 20..31

  expandFirstTwelve(w);
  expandLastFour(w);
  compress<Function::Parity>(state, w, 8, k1);         // 32..39
  compress<Function::Majority>(state, w + 8, 8, k2);   // 40..47

  expandFirstTwelve(w);
  expandLastFour(w);
  compress<Function::Majority>(state, w, 12, k2);      // 48..59
  compress<Function::Parity>(state, w + 12, 4, k3);    // 60..63

  expandFirstTwelve(w);
  compress<Function::Parity>(state, w, 12, k3);        // 64..75
  if (state[0] != job.requiredA76) return false;

  expandLastFour(w);
  compress<Function::Parity>(state, w + 12, 4, k3);    // 76..79
  return memcmp(state, job.target, sizeof(state)) == 0;
}
