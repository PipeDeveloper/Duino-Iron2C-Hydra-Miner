#pragma once

// 1. Board and firmware profile
// Leave all three lines commented out to use the MCU selected in Tools > Chip.
// In Arduino IDE, uncomment at most one line to force a profile.
// PlatformIO selects the MCU from the environment automatically.
//   TARGET_ATTINY25  Compact profile for 2 KB flash and 128 B SRAM
//   TARGET_ATTINY45  Profile for 4 KB flash and 256 B SRAM
//   TARGET_ATTINY85  Profile for 8 KB flash and 512 B SRAM
#ifndef TARGET_AUTO_PIO
// #define TARGET_ATTINY25
// #define TARGET_ATTINY45
// #define TARGET_ATTINY85
#endif

// 2. Worker settings
// 0 loads the I2C address from EEPROM or uses 0x30 if unassigned.
// 1 through 36 set a fixed slot at startup, even after an EEPROM erase.
#define WORKER_SLOT 0

// Status LED bit on port B. PB1 is physical pin 6. SDA is PB0 and SCL is PB2.
#define LED_PIN 1

// Set to 1 for an active-low LED.
#define LED_ACTIVE_LOW 0

// Set to 1 to enable the four-second watchdog timer.
#define WDT_EN 1
