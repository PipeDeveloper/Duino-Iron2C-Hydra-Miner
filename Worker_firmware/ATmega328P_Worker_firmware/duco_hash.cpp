#include "duco_hash.h"
#include "Bus.h"
#include <string.h>
#include <avr/pgmspace.h>

// Assembly uses the AVR-GCC ABI. Only the main loop accesses the job state.
extern "C" bool hydraSha1PassesFilter(const uint32_t *words, const uint32_t *round10State,
                                      uint32_t *hitState, const uint32_t *requiredA76);
extern "C" void hydraApplyScheduleDelta(uint32_t *words, uint8_t kernelIndex);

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
// Construct the padded block when a job starts or the decimal length changes.
void rebuildSchedule(uint32_t *w, const char *digits, uint8_t length) {
  uint8_t suffix[8] = {};
  memcpy(suffix, digits, length);
  suffix[length] = 0x80;
  w[10] = bigEndian(suffix);
  w[11] = bigEndian(suffix + 4);
  w[12] = w[13] = w[14] = 0;
  w[15] = (40U + length) * 8U;
  for (uint8_t t = 16; t < 76; ++t)
    w[t] = rol1(w[t - 3] ^ w[t - 8] ^ w[t - 14] ^ w[t - 16]);
}

void updateSchedule(DucoHashJob &job, const char *digits, uint8_t length) {
  bool rebuild = job.lastLength != length;
  if (!rebuild) {
    // The SHA-1 schedule is linear under XOR. Each changed digit contributes
    // an independent mask. Decimal increments produce 1, 3, 7, 15, or 9.
    static const uint8_t indexForXor[16] PROGMEM = {
      255, 0, 255, 1, 255, 255, 255, 2, 255, 4, 255, 255, 255, 255, 255, 3
    };
    for (uint8_t i = 0; i < length; ++i) {
      const uint8_t difference = uint8_t(digits[i] ^ job.lastDigits[i]);
      if (!difference) continue;
      const uint8_t index = pgm_read_byte(indexForXor + difference);
      if (index == 255) { rebuild = true; break; }
      hydraApplyScheduleDelta(job.words, 5 * i + index);
      job.lastDigits[i] = digits[i];
    }
  }
  if (rebuild) {
    rebuildSchedule(job.words, digits, length);
    memcpy(job.lastDigits, digits, length);
    job.lastLength = length;
  }
}
} // namespace

void prepareHash(DucoHashJob &job, const char *prefix, const uint8_t *target) {
  for (uint8_t i = 0; i < 10; ++i)
    job.words[i] = bigEndian(reinterpret_cast<const uint8_t *>(prefix) + 4 * i);
  for (uint8_t i = 0; i < 5; ++i) {
    const uint32_t iv = pgm_read_dword(initial + i);
    job.round10State[i] = iv;
    job.target[i] = bigEndian(target + 4 * i) - iv;
  }
  compress<true>(job.round10State, job.words, 10);
  // The assembly rounds carry the following round's Boolean term in E and
  // keep B rotated. These two operations at round 10 are fixed for this job.
  uint32_t *s = job.round10State;
  s[4] += (s[3] ^ (s[1] & (s[2] ^ s[3]))) + 0x5a827999UL;
  s[1] = (s[1] >> 2) | (s[1] << 30);
  job.lastLength = 0;
  // E after 80 rounds is ROR2(A after 76 rounds), before feed-forward.
  job.requiredA76 = (job.target[4] << 2) | (job.target[4] >> 30);
}

bool matchesNonce(DucoHashJob &job, const char *digits, uint8_t length) {
  updateSchedule(job, digits, length);
  uint32_t state[5];
  if (!hydraSha1PassesFilter(job.words + 10, job.round10State, state, &job.requiredA76))
    return false;

  uint32_t *w = job.words;
  for (uint8_t t = 76; t < 80; ++t)
    w[t] = rol1(w[t - 3] ^ w[t - 8] ^ w[t - 14] ^ w[t - 16]);
  compress<false>(state, w + 76, 4);
  return memcmp(state, job.target, sizeof(state)) == 0;
}
