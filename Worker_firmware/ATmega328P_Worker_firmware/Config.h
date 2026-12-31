#pragma once

// 0 loads the I2C address from EEPROM (migrating legacy slots 1..12 from byte 0),
// or listens at 0x30 when unassigned.
// 1..36 assigns a fixed slot at startup, even after an EEPROM erase.
#define WORKER_SLOT 0

// Status LED bit on Port B (PB5 = D13 / SCK on Arduino Uno, Nano and MiniCore).
#define LED_PIN 5

// Set to 1 for an active-low onboard LED.
#define LED_ACTIVE_LOW 0

// Nominal four-second hardware watchdog (WDP3).
// Arduino AVR Boards defines ARDUINO_AVR_NANO for both classic Nano bootloaders,
// so the default stays 0 there unless overridden. PlatformIO selects WDT_EN per
// Nano profile in boards.ini.
#ifndef WDT_EN
  #if defined(ARDUINO_AVR_UNO) || defined(ARDUINO_AVR_ATmega328) || \
      defined(ARDUINO_AVR_ATmega328P) || defined(ARDUINO_AVR_ATmega328PB)
    #define WDT_EN 1
  #else
    // Includes legacy ATmegaBOOT Nano boards and unknown board profiles.
    #define WDT_EN 0
  #endif
#endif

#if defined(HYDRA_LEGACY_BOOTLOADER) && HYDRA_LEGACY_BOOTLOADER && WDT_EN
#error "Legacy ATmegaBOOT requires WDT_EN=0. Check the selected bootloader."
#endif

#if WORKER_SLOT < 0 || WORKER_SLOT > 36
#error "WORKER_SLOT must be between 0 and 36"
#endif

#if WDT_EN != 0 && WDT_EN != 1
#error "WDT_EN must be 0 or 1"
#endif
#if LED_ACTIVE_LOW != 0 && LED_ACTIVE_LOW != 1
#error "LED_ACTIVE_LOW must be 0 or 1"
#endif
#if LED_PIN < 0 || LED_PIN > 7
#error "LED_PIN must be a Port B bit number"
#endif
#if defined(F_CPU) && F_CPU != 16000000UL && F_CPU != 8000000UL
#error "Unsupported F_CPU clock; select 16 MHz external or 8 MHz internal"
#endif
#if defined(F_CPU) && F_CPU == 16000000UL && LED_PIN >= 6
#error "The external 16 MHz crystal uses PB6/PB7. Select LED_PIN 0..5."
#endif
