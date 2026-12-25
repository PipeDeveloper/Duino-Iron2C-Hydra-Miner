#include "duco_hash.h"
#include "Bus.h"
#include <string.h>
#include <avr/pgmspace.h>

// Keep symbol unmangled and visible to non-LTO assembly (.S) under -flto.
DucoHashJob ducoJob __attribute__((used, externally_visible));

static_assert(__builtin_offsetof(DucoHashJob, words) == 0, "ASM ducoJob.words offset");
static_assert(__builtin_offsetof(DucoHashJob, round12Base) == 320, "ASM ducoJob.round12Base offset");
static_assert(__builtin_offsetof(DucoHashJob, decade5) == 340, "ASM ducoJob.decade5 offset");
static_assert(__builtin_offsetof(DucoHashJob, requiredA76) == 392, "ASM ducoJob.requiredA76 offset");

// Assembly uses the AVR-GCC ABI. Only the main loop accesses ducoJob.
extern "C" bool hydraSha1PassesFilter(const uint32_t *words10, const uint32_t *round12Base,
                                      uint32_t *hitState, const uint32_t *requiredA76);
extern "C" uint8_t hydraSearchDecadeShort(uint32_t *hitState, uint16_t mode);
extern "C" uint8_t hydraSearchDecade5(uint32_t *hitState, uint8_t reverseFlag);
extern "C" void hydraApplyScheduleDelta(uint32_t *words, uint8_t kernelIndex);

namespace {
static_assert(Bus::maxNonce < 100000, "Review the single-block decimal suffix");

constexpr uint32_t kSha0 = 0x5a827999UL;
constexpr uint32_t kSha1 = 0x6ed9eba1UL;
constexpr uint32_t kSha3 = 0xca62c1d6UL;

const uint32_t initial[5] PROGMEM = {
  0x67452301UL, 0xefcdab89UL, 0x98badcfeUL, 0x10325476UL, 0xc3d2e1f0UL
};

// Kept in initialized SRAM (.data, 10 B): 2-cycle LD on ATmega328P vs 3-cycle LPM.
const uint8_t grayFwdRam[10] = {
  0, 8, 9, 1, 3, 2, 6, 7, 5, 4
};

inline uint32_t bigEndian(const uint8_t *p) {
  return (uint32_t(p[0]) << 24) | (uint32_t(p[1]) << 16) |
         (uint32_t(p[2]) << 8) | uint32_t(p[3]);
}

inline uint32_t rol1(uint32_t x) {
  asm(
    "lsl %A0 \n\t"
    "rol %B0 \n\t"
    "rol %C0 \n\t"
    "rol %D0 \n\t"
    "adc %A0, __zero_reg__ \n\t"
    : "+r" (x)
  );
  return x;
}

// Loop-free 11-cycle AVR5e 32-bit ROR2.
inline uint32_t ror2_32(uint32_t x) {
  asm(
    "mov __tmp_reg__, %A0 \n\t"
    "lsr __tmp_reg__ \n\t"
    "ror %D0 \n\t"
    "ror %C0 \n\t"
    "ror %B0 \n\t"
    "ror %A0 \n\t"
    "lsr __tmp_reg__ \n\t"
    "ror %D0 \n\t"
    "ror %C0 \n\t"
    "ror %B0 \n\t"
    "ror %A0 \n\t"
    : "+r" (x)
  );
  return x;
}

// Loop-free 16-cycle AVR5e 32-bit ROL5 via ROL8(ROR3(x)) without touching __zero_reg__.
inline uint32_t rol5_32(uint32_t x) {
  uint32_t out;
  asm(
    "mov __tmp_reg__, %A1 \n\t"
    "lsr __tmp_reg__ \n\t"
    "ror %D1 \n\t"
    "ror %C1 \n\t"
    "ror %B1 \n\t"
    "ror %A1 \n\t"
    "lsr __tmp_reg__ \n\t"
    "ror %D1 \n\t"
    "ror %C1 \n\t"
    "ror %B1 \n\t"
    "ror %A1 \n\t"
    "lsr __tmp_reg__ \n\t"
    "ror %D1 \n\t"
    "ror %C1 \n\t"
    "ror %B1 \n\t"
    "ror %A1 \n\t"
    "mov %A0, %D1 \n\t"
    "mov %B0, %A1 \n\t"
    "mov %C0, %B1 \n\t"
    "mov %D0, %C1 \n\t"
    : "=&r" (out), "+r" (x)
  );
  return out;
}

// Used once per job (rounds 0..9) and for candidates passing the 32-bit filter (rounds 76..79).
template<bool prefix>
void compress(uint32_t *state, const uint32_t *word, uint8_t count) {
  uint32_t a = state[0], b = state[1], c = state[2], d = state[3], e = state[4];
  for (uint8_t i = 0; i < count; ++i) {
    const uint32_t f = prefix ? (d ^ (b & (c ^ d))) : (b ^ c ^ d);
    const uint32_t k = prefix ? kSha0 : kSha3;
    const uint32_t next = rol5_32(a) + f + e + word[i] + k;
    e = d;
    d = c;
    c = ror2_32(b);
    b = a;
    a = next;
  }
  state[0] = a;
  state[1] = b;
  state[2] = c;
  state[3] = d;
  state[4] = e;
}

// Construct the padded block when a job starts or the decimal length changes (at most 5x/job).
// Pre-folds K_t into schedule slots W16, W17, W20, W23 that never depend on W10 or W11.
void rebuildSchedule(uint32_t *w, const char *digits, uint8_t length) {
  uint8_t suffix[8] = {0, 0, 0, 0, 0, 0, 0, 0};
  memcpy(suffix, digits, length);
  suffix[length] = 0x80;
  w[10] = bigEndian(suffix);
  w[11] = bigEndian(suffix + 4);
  w[12] = w[13] = w[14] = 0;
  w[15] = (40U + length) * 8U;
  for (uint8_t t = 16; t < 76; ++t)
    w[t] = rol1(w[t - 3] ^ w[t - 8] ^ w[t - 14] ^ w[t - 16]);

  w[16] += kSha0;
  w[17] += kSha0;
  w[20] += kSha1;
  w[23] += kSha1;
}

// Linear GF(2) schedule update using the 20 single-bit basis kernels {1, 2, 4, 8}.
void updateSchedule(DucoHashJob &job, const char *digits, uint8_t length) {
  if (job.lastLength == length) {
    for (uint8_t i = 0; i < length; ++i) {
      const uint8_t diff = uint8_t(digits[i] ^ job.lastDigits[i]);
      if (!diff) continue;
      const uint8_t base = uint8_t(4U * i);
      if (diff & 1U) hydraApplyScheduleDelta(job.words, base);
      if (diff & 2U) hydraApplyScheduleDelta(job.words, uint8_t(base + 1U));
      if (diff & 4U) hydraApplyScheduleDelta(job.words, uint8_t(base + 2U));
      if (diff & 8U) hydraApplyScheduleDelta(job.words, uint8_t(base + 3U));
      job.lastDigits[i] = digits[i];
    }
    return;
  }
  rebuildSchedule(job.words, digits, length);
  memcpy(job.lastDigits, digits, length);
  job.lastLength = length;
}

inline void prepareDecade5(DucoHashJob &job) {
  const uint32_t *w = job.words;
  const uint32_t a11 = job.round12Base[4] + w[10];
  const uint32_t a12Zero = rol5_32(a11) + job.r11Base5;
  const uint32_t a12Lo24 = a12Zero & 0x00ffffffUL;
  const uint32_t c12 = job.round12Base[0];
  const uint32_t d12 = job.round12Base[1];
  const uint32_t c13 = ror2_32(a11);
  const uint32_t c13XorD13 = c13 ^ c12;
  const uint32_t r12Const = (d12 ^ (a11 & job.c12XorD12)) + job.round12Base[2];

  job.decade5.r13Const = ((c12 ^ (a12Lo24 & c13XorD13)) & 0x00ffffffUL) + job.d12PlusK0;
  job.decade5.a13Base = r12Const + rol5_32(a12Lo24);
  job.decade5.c14Base = ror2_32(a12Lo24);
  job.decade5.c13 = c13;
  job.decade5.a12Hi = uint8_t(a12Zero >> 24);
  job.decade5.c13XorD13Hi = uint8_t(c13XorD13 >> 24);
  job.decade5.r15Const = c13 + (360UL + kSha0);

  // Pre-fold the 6 additional W[t] + K_t words invariant across W11 unit steps.
  job.decade5.wkd5[0] = w[18] + kSha0;
  job.decade5.wkd5[1] = w[21] + kSha1;
  job.decade5.wkd5[2] = w[24] + kSha1;
  job.decade5.wkd5[3] = w[26] + kSha1;
  job.decade5.wkd5[4] = w[29] + kSha1;
  job.decade5.wkd5[5] = w[32] + kSha1;
}

bool verifyFinalRounds(DucoHashJob &job, uint32_t *state) {
  uint32_t *w = job.words;
  w[76] = rol1(w[73] ^ w[68] ^ w[62] ^ w[60]);
  w[77] = rol1(w[74] ^ w[69] ^ w[63] ^ w[61]);
  w[78] = rol1(w[75] ^ w[70] ^ w[64] ^ w[62]);
  w[79] = rol1(w[76] ^ w[71] ^ w[65] ^ w[63]);
  compress<false>(state, w + 76, 4);
  uint32_t diff = 0;
  for (uint8_t i = 0; i < 5; ++i) diff |= (state[i] ^ job.target[i]);
  return diff == 0;
}
} // namespace

uint8_t grayDigitAt(bool reverse, uint8_t step) {
  return grayFwdRam[reverse ? uint8_t(9U - step) : step];
}

void prepareHash(DucoHashJob &job, const char *prefix, const uint8_t *target) {
  const uint8_t *p = reinterpret_cast<const uint8_t *>(prefix);
  for (uint8_t i = 0; i < 10; ++i)
    job.words[i] = bigEndian(p + 4 * i);

  uint32_t s[5];
  for (uint8_t i = 0; i < 5; ++i) {
    const uint32_t iv = pgm_read_dword(initial + i);
    s[i] = iv;
    job.target[i] = bigEndian(target + 4 * i) - iv;
  }
  compress<true>(s, job.words, 10);

  const uint32_t a10 = s[0], b10 = s[1], c10 = s[2], d10 = s[3], e10 = s[4];
  const uint32_t c12 = ror2_32(a10);
  const uint32_t d12 = ror2_32(b10);
  const uint32_t r11Base = (c10 ^ (a10 & (d12 ^ c10))) + d10 + kSha0;

  job.round12Base[0] = c12;
  job.round12Base[1] = d12;
  job.round12Base[2] = c10 + kSha0;
  job.round12Base[3] = r11Base;
  job.round12Base[4] = rol5_32(a10) + (d10 ^ (b10 & (c10 ^ d10))) + e10 + kSha0;

  job.r11Base5 = r11Base + 0x30800000UL;
  job.c12XorD12 = c12 ^ d12;
  job.d12PlusK0 = d12 + kSha0;
  job.decade5.r14Const = c12 + kSha0;
  job.decade5.d13Hi = uint8_t(c12 >> 24);
  job.decade5.reservedPad = 0;

  job.lastLength = 0;
  // E after 80 rounds is ROR2(A after 76 rounds), before feed-forward.
  job.requiredA76 = (job.target[4] << 2) | (job.target[4] >> 30);
}

bool matchesNonce(DucoHashJob &job, const char *digits, uint8_t length) {
  updateSchedule(job, digits, length);
  uint32_t state[5];
  if (!hydraSha1PassesFilter(job.words + 10, job.round12Base, state, &job.requiredA76))
    return false;
  return verifyFinalRounds(job, state);
}

bool searchDecade(DucoHashJob &job, char *digits, uint8_t length,
                  bool reverseUnits, uint8_t &hitUnit) {
  digits[length - 1] = reverseUnits ? '4' : '0';
  updateSchedule(job, digits, length);

  uint32_t state[5];
  uint8_t step;
  if (length == 5) {
    prepareDecade5(job);
    step = hydraSearchDecade5(state, reverseUnits ? 1U : 0U);
    if (step == 0xFF) {
      const char endChar = reverseUnits ? '0' : '4';
      // Synchronize W11 MSB once per decade since hydraDelta4_*_d5 skips W11[3].
      job.words[11] = (uint32_t(uint8_t(endChar)) << 24) | 0x00800000UL;
      job.lastDigits[4] = endChar;
      digits[4] = endChar;
      return false;
    }
    const uint8_t u = grayDigitAt(reverseUnits, step);
    const char hitChar = char('0' + u);
    job.words[11] = (uint32_t(uint8_t(hitChar)) << 24) | 0x00800000UL;
    job.lastDigits[4] = hitChar;
    digits[4] = hitChar;
    if (verifyFinalRounds(job, state)) {
      hitUnit = u;
      return true;
    }
  } else {
    const uint32_t savedR11 = job.round12Base[3];
    job.round12Base[3] = savedR11 + job.words[11];
    const uint16_t mode = uint16_t(4U * (length - 1U)) |
                          (uint16_t(reverseUnits ? 1U : 0U) << 8);
    step = hydraSearchDecadeShort(state, mode);
    job.round12Base[3] = savedR11;
    if (step == 0xFF) {
      const char endChar = reverseUnits ? '0' : '4';
      job.lastDigits[length - 1] = endChar;
      digits[length - 1] = endChar;
      return false;
    }
    const uint8_t u = grayDigitAt(reverseUnits, step);
    job.lastDigits[length - 1] = char('0' + u);
    digits[length - 1] = char('0' + u);
    if (verifyFinalRounds(job, state)) {
      hitUnit = u;
      return true;
    }
  }

  // Rare 1-in-2^32 A76 collision fallback: finish remaining steps of the decade.
  for (uint8_t k = uint8_t(step + 1U); k < 10U; ++k) {
    const uint8_t nextU = grayDigitAt(reverseUnits, k);
    digits[length - 1] = char('0' + nextU);
    if (matchesNonce(job, digits, length)) {
      hitUnit = nextU;
      return true;
    }
  }
  return false;
}
