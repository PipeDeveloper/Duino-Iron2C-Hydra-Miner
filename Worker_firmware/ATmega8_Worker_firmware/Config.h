#pragma once

// 0 loads the I2C address from EEPROM (including legacy slots 1..12 at byte 0),
// or listens at 0x30 when unassigned.
// 1..36 assigns a fixed slot at startup, even after an EEPROM erase.
#define WORKER_SLOT 0

// ATmega8 status LED on Arduino D13 (LED_BUILTIN in MiniCore).
// The assembly driver uses PORTB bit 5 for D13.
#define LED_PIN 5

// Set to 1 if the LED turns on when the output is LOW.
#define LED_ACTIVE_LOW 0

// Set to 1 to enable the hardware watchdog timer (~2.1 s nominal period on ATmega8).
#define WDT_EN 1

#if WORKER_SLOT < 0 || WORKER_SLOT > 36
#error "WORKER_SLOT must be between 0 and 36"
#endif
