#include "duco_hash.h"
#include "Bus.h"
#include <string.h>
#include <avr/pgmspace.h>

// AVR-ABI entry point. The TWI handler never touches the schedule or SHA-1 state.
extern "C" void hydraSha1Rounds10To75(uint32_t *ring, const uint32_t *prefixState,
                                      uint32_t *outState);

namespace {
static_assert(Bus::maxNonce < 100000, "Review the single-block decimal suffix");
const uint32_t initial[5] PROGMEM = {
  0x67452301UL, 0xefcdab89UL, 0x98badcfeUL, 0x10325476UL, 0xc3d2e1f0UL
};

inline uint32_t bigEndian(const uint8_t *p) {
  return (uint32_t(p[0]) << 24) | (uint32_t(p[1]) << 16) |
         (uint32_t(p[2]) << 8) | uint32_t(p[3]);
}

inline uint32_t rol1(uint32_t x) { return (x << 1) | (x >> 31); }

// Only used once per job (rounds 0..9) and for candidates passing the filter
// (rounds 76..79). The per-candidate rounds live in sha1_rounds.S.
template<bool prefix>
void compress(uint32_t *state, const uint32_t *word, uint8_t count) {
  uint32_t a = state[0], b = state[1], c = state[2], d = state[3], e = state[4];
  for (uint8_t i = 0; i < count; ++i) {
    const uint32_t f = prefix ? (d ^ (b & (c ^ d))) : (b ^ c ^ d);
    const uint32_t k = prefix ? 0x5a827999UL : 0xca62c1d6UL;
    const uint32_t next = ((a << 5) | (a >> 27)) + f + e + word[i] + k;
    e = d;
    d = c;
    c = (b >> 2) | (b << 30);
    b = a;
    a = next;
  }
  state[0] = a;
  state[1] = b;
  state[2] = c;
  state[3] = d;
  state[4] = e;
}
} // namespace

void prepareHash(DucoHashJob &job, const char *prefix, const uint8_t *target) {
  for (uint8_t i = 0; i < 10; ++i)
    job.scheduleSeeds[i] = bigEndian(reinterpret_cast<const uint8_t *>(prefix) + 4 * i);
  for (uint8_t i = 0; i < 5; ++i) {
    const uint32_t iv = pgm_read_dword(initial + i);
    job.afterPrefix[i] = iv;
    job.target[i] = bigEndian(target + 4 * i) - iv;
  }
  compress<true>(job.afterPrefix, job.scheduleSeeds, 10);
  // Per-job seeds for W16..W25. Prefix rounds have consumed W0..W9.
  // Fold their fixed XOR terms here, before the nonce and padding are known.
  uint32_t *w = job.scheduleSeeds;
  const uint32_t w16 = rol1(w[0] ^ w[2] ^ w[8]);
  const uint32_t w17 = rol1(w[1] ^ w[3] ^ w[9]);
  const uint32_t w20 = rol1(w[4] ^ w[6] ^ w17);
  w[0] = w16;
  w[1] = w17;
  w[2] ^= w[4];
  w[3] ^= w16 ^ w[5];
  w[4] = w20;
  w[5] ^= w[7];
  w[6] ^= w[8];
  w[7] ^= w20 ^ w[9];
  w[8] ^= w16;
  w[9] ^= w17;
  // E after 80 rounds is ROR2(A after 76 rounds), before feed-forward.
  job.requiredA76 = (job.target[4] << 2) | (job.target[4] >> 30);
}

bool matchesNonce(const DucoHashJob &job, const char *digits, uint8_t length) {
  static uint32_t w[16]; // Owned by the main loop. The TWI ISR uses separate buffers.
  memcpy(w, job.scheduleSeeds, sizeof(job.scheduleSeeds));
  uint8_t suffix[8] = {};
  memcpy(suffix, digits, length);
  suffix[length] = 0x80;
  w[10] = bigEndian(suffix);
  w[11] = bigEndian(suffix + 4);
  w[12] = w[13] = w[14] = 0;
  w[15] = (40U + length) * 8U;

  uint32_t state[5];
  hydraSha1Rounds10To75(w, job.afterPrefix, state);
  if (state[0] != job.requiredA76) return false;

  for (uint8_t i = 12; i < 16; ++i)
    w[i] = rol1(w[i] ^ w[(i + 13) & 15] ^ w[(i + 8) & 15] ^ w[(i + 2) & 15]);
  compress<false>(state, w + 12, 4);
  return memcmp(state, job.target, sizeof(state)) == 0;
}
