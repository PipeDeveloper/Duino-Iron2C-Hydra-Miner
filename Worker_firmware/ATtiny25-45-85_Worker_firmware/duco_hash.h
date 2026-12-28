#pragma once
#include <stdint.h>
#include "Profile.h"

#if TINY_PROFILE == 85
extern "C" uint32_t ducoW[77];
#else
extern "C" uint32_t ducoW[16];
#endif

extern "C" void hydraPrepareJobAsm();
extern "C" uint8_t hydraCheckNonceAsm(uint16_t candidate);

inline void invokeHydraPrepareJob() {
#ifdef __AVR__
  asm volatile(
#if defined(__AVR_HAVE_JMP_CALL__)
    "call hydraPrepareJobAsm"
#else
    "rcall hydraPrepareJobAsm"
#endif
    :
    :
    : "r0", "r2", "r3", "r4", "r5", "r6", "r7", "r8", "r9",
      "r10", "r11", "r12", "r13", "r14", "r15", "r16", "r17",
      "r18", "r19", "r20", "r21", "r22", "r23", "r24", "r25",
      "r26", "r27", "r30", "r31", "memory", "cc"
  );
#else
  hydraPrepareJobAsm();
#endif
}

inline uint8_t invokeHydraCheckNonce(uint16_t candidate) {
#ifdef __AVR__
  register uint16_t r24_25 asm("r24") = candidate;
  asm volatile(
#if defined(__AVR_HAVE_JMP_CALL__)
    "call hydraCheckNonceAsm"
#else
    "rcall hydraCheckNonceAsm"
#endif
    : "+r" (r24_25)
    :
    : "r0", "r2", "r3", "r4", "r5", "r6", "r7", "r8", "r9",
      "r10", "r11", "r12", "r13", "r14", "r15", "r16", "r17",
      "r18", "r19", "r20", "r21", "r22", "r23", "r26", "r27",
      "r30", "r31", "memory", "cc"
  );
  return uint8_t(r24_25);
#else
  return hydraCheckNonceAsm(candidate);
#endif
}
