#pragma once
#include "Config.h"

#define FW_MAJOR 1
#define FW_MINOR 0
#define FW_PATCH 0

#if (defined(TARGET_ATTINY25) + defined(TARGET_ATTINY45) + defined(TARGET_ATTINY85)) > 1
#error "Uncomment at most ONE of TARGET_ATTINY25, TARGET_ATTINY45, or TARGET_ATTINY85 in Config.h"
#endif

#if defined(TARGET_ATTINY25)
  #define TINY_PROFILE 25
#elif defined(TARGET_ATTINY45)
  #if defined(__AVR_ATtiny25__)
    #error "TARGET_ATTINY45 exceeds ATtiny25 memory; change Tools -> Chip or use TARGET_ATTINY25"
  #endif
  #define TINY_PROFILE 45
#elif defined(TARGET_ATTINY85)
  #if defined(__AVR_ATtiny25__) || defined(__AVR_ATtiny45__)
    #error "TARGET_ATTINY85 exceeds ATtiny25/45 memory; select ATtiny85 in Tools -> Chip"
  #endif
  #define TINY_PROFILE 85
#else
  #if defined(__AVR_ATtiny25__)
    #define TINY_PROFILE 25
  #elif defined(__AVR_ATtiny45__)
    #define TINY_PROFILE 45
  #elif defined(__AVR_ATtiny85__) || defined(__AVR_ATmega328P__)
    #define TINY_PROFILE 85
  #else
    #error "Select ATtiny25, ATtiny45, ATtiny85 (ATTinyCore / PlatformIO) or ATmega328P (simavr_check)"
  #endif
#endif

#if WORKER_SLOT < 0 || WORKER_SLOT > 36
#error "WORKER_SLOT must be between 0 and 36"
#endif
