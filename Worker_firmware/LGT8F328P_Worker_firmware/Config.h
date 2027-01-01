#pragma once

// 0 loads the I2C address from emulated E2PROM (migrating legacy slots 1..12 from byte 0),
// or listens at 0x30 when unassigned.
// 1..36 assigns a fixed slot at startup, even after an E2PROM/flash erase.
#define WORKER_SLOT 0

// Status LED bit on Port B (PB5 = D13 / SCK on LGT8F328P MiniEVB).
#define LED_PIN 5

// Set to 1 for an active-low onboard LED.
#define LED_ACTIVE_LOW 0

// Uncomment to disable the watchdog for a bootloader that cannot recover after a watchdog reset.
// #define WDT_EN 0

// The C++ core imports the variant through Arduino.h. Assembler inputs only
// see the board ID and oscillator flags passed by LGT8fx Boards 3.4.0.
#if defined(HYDRA_HOST_TEST) || defined(HYDRA_SIMAVR)
  #define HYDRA_LGT_TARGET 0
#elif defined(__LGT8FX8P__) || (defined(ARDUINO_AVR_LARDU_328E) && defined(__AVR_ATmega328P__) && defined(F_OSC) && defined(E2PROM_KB))
  #define HYDRA_LGT_TARGET 1
#else
  #error "Select LGT8F328P (328P-LQFP32) with LGT8fx Boards or use simavr_check."
#endif

// Nominal 4 s watchdog on LGT hardware. The simulator defaults to off.
#ifndef WDT_EN
  #define WDT_EN HYDRA_LGT_TARGET
#endif
#if WDT_EN != 0 && WDT_EN != 1
  #error "WDT_EN must be 0 or 1"
#endif
#if HYDRA_LGT_TARGET
  #if !defined(E2PROM_KB) || E2PROM_KB != 1
    #error "Select 1 KB of emulated E2PROM for this worker."
  #endif
  #if CLOCK_SOURCE != 1 || F_OSC != 32000000UL || !defined(F_DIV) || F_DIV < 1
    #error "Select the internal 32 MHz oscillator and a valid divider."
  #elif (F_OSC / F_DIV) != F_CPU
    #error "The oscillator and clock divider must match F_CPU."
  #endif
#endif

#if WORKER_SLOT < 0 || WORKER_SLOT > 36
#error "WORKER_SLOT must be between 0 and 36"
#endif
#if LED_PIN < 0 || LED_PIN > 7
#error "LED_PIN must be a Port B bit number (0..7)"
#endif
#if LED_ACTIVE_LOW != 0 && LED_ACTIVE_LOW != 1
#error "LED_ACTIVE_LOW must be 0 or 1"
#endif
#if defined(F_CPU) && F_CPU != 32000000UL && F_CPU != 16000000UL && F_CPU != 8000000UL
#error "Unsupported F_CPU clock; select 32 MHz, 16 MHz or 8 MHz"
#endif
