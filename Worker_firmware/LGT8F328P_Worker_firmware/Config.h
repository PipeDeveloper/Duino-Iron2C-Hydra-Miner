#pragma once
// 0 loads the address from emulated EEPROM, including legacy Tiny slots at byte 0.
// 1..36 assigns a fixed slot at startup, even after an EEPROM/flash erase.
#define WORKER_SLOT 0
// Set to 1 for an active-low onboard LED.
#define LED_ACTIVE_LOW 0
#if WORKER_SLOT < 0 || WORKER_SLOT > 36
#error "WORKER_SLOT must be between 0 and 36"
#endif
