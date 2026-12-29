#pragma once

// 0 loads the I2C address from EEPROM (automatically migrating legacy slots 1..12 from byte 0),
// or listens at 0x30 when unassigned.
// 1..36 assigns a fixed slot at startup, even after an EEPROM erase.
#define WORKER_SLOT 0

// Status LED bit on Port B (PB5 = MiniCore D13 / LED_BUILTIN).
#define LED_PIN 5

// Set to 1 for an active-low onboard LED.
#define LED_ACTIVE_LOW 0

// Enabled by default (nominal 4 s). Set to 0 only with WDTON unprogrammed.
#define WDT_EN 1

#if WORKER_SLOT < 0 || WORKER_SLOT > 36
#error "WORKER_SLOT must be between 0 and 36"
#endif

#if WDT_EN != 0 && WDT_EN != 1
#error "WDT_EN must be 0 or 1"
#endif
