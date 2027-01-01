# Changelog

## LGT8F328P worker 1.1.0

- Select the LGT8fx target consistently in C++ and assembly. Keep the core clock divider, use the LGT 32 kHz watchdog with a nominal four-second timeout and allow disabling it in Config.h.
- Verify the saved E2PROM address before enabling a slot. Reject conflicting assignments and expired I²C continuations. Keep the 1.0.0 signature and the protocol v1 frame sizes.
- Set bit 1 (`0x02`) in the existing capabilities byte on LGT hardware at either clock. Keep the simulator at `0x01`.
- Share the 32 and 16 MHz profiles between PlatformIO projects and include both in the Arduino CLI and PlatformIO workflow matrices. Record verified Arduino CLI and PlatformIO memory totals for both clocks separately from earlier performance tests.

## ESP8266 and ESP32 masters 1.1.3

- Recognize LGT8F328P by signature and capability flags at 16 and 32 MHz, retaining the 32 MHz fallback for unmarked devices. Use the existing result accounting for identified LGT8F328P 1.1.0 workers at both clocks. Preserve previous reporting for LGT 1.0.0 and unmarked 16 MHz workers.
- Use the same rate calculation for identified ATmega328 family 1.3.1 workers at 8 or 16 MHz. Add ESP32 DevKit V1 to both CI workflows.

## ATmega328 family worker 1.3.1

- Update the ATmega328 worker and document its private assembly interface and timer ownership. Add compile-time checks for the slot map, packet sizes and clock settings. Record local slot 0 build sizes, simulated watchdog recovery and the reported hardware rate of 4,190–4,215 H/s per worker.
- Stage partial I²C uploads separately. Commit only a complete, valid job, preserve the previous result on failure and latch each status read. Keep protocol v1 and the EEPROM slot map.
- Default to EEPROM addressing (slot 0). Reserve PB6 and PB7 for the 16 MHz crystal. Keep the CRC-8 table in flash.
- Configure the watchdog in AVR startup before BSS initialization. Use four seconds on Uno R3, MiniCore and PlatformIO Nano Optiboot. Default to off for both Arduino Nano selections and unknown boards. Reject an enabled watchdog on the PlatformIO legacy Nano profile.
- Use the same two assembly sources for the standalone and root PlatformIO projects. Include nine ATmega328 profiles in each build workflow and check the selected watchdog policy in the linked image.

## ATmega168 / 168A / 168P / 168PA worker 1.2.0

- Commit a new job only after a matching, CRC-checked `BEGIN`, `TAIL` and `START`. Latch each status reply for the entire read.
- Enable the nominal four-second watchdog by default and explicitly disable it on startup when `WDT_EN` is zero and the fuse permits it.
- Keep assembly-only entry points private. Document the four build profiles, linked memory use, stack estimate and I²C level shifting in the worker guide.
- Discard incomplete transfers after invalid frames, bus errors, stalled SCL or a missing continuation. Preserve running jobs and completed results on invalid input.
- Convert elapsed Timer1 ticks to whole milliseconds in the full 32-bit idle field at both clock rates.
- Share four PlatformIO profiles between the standalone and root projects. Cover both variants at 8 and 16 MHz in the Arduino CLI and PlatformIO matrices.

## ATmega8 / ATmega8A worker 1.2.0

- Replaced the C++ worker with the ATmega8 assembly implementation. Hydra I²C v1 and the EEPROM slot map remain unchanged.
- Discard incomplete transfers on TWI errors or SCL timeouts and reject zero job IDs before changing the active ID.
- Report idle time in whole milliseconds using the full 32-bit field and resample Timer0 when an overflow is pending.
- Added shared PlatformIO profiles for 16 MHz external and 8 MHz internal clocks. The `worker` alias keeps existing 16 MHz builds working. Both clocks are covered by the PlatformIO and Arduino CLI matrices.
- Documented MiniCore pin names, the 7,764 B UART0 build and its 400 B global SRAM usage.

## ATmega328P worker 1.3.0

- Improved the algorithm implementation and tuned the AVR assembly for the ATmega328P architecture.
- Updated the firmware version in the I²C device information reply to 1.3.0. Protocol v1 and the EEPROM slot map remain unchanged.
- Recorded a reported hardware rate of 3,860 H/s. Arduino IDE reported 29,330 of 30,720 bytes of program space and 686 of 2,048 bytes of global SRAM.
- Kept the Uno serial profile local to the worker project and isolated its build settings from other firmwares.

## ESP32 master 1.0.0

Initial public ESP32 master firmware. The Arduino IDE guide recommends Arduino-ESP32 3.3.12 and documents the verified Windows pre-link workaround for 4.0.0 installations with spaces in the core path.

## Initial versions

| Firmware | Version |
| --- | --- |
| ESP32 Master | 1.0.0 |
| ESP8266 Master | 1.0.0 |
| ATmega8 Worker | 1.1.0 |
| ATmega168 Worker | 1.1.0 |
| ATmega328P Worker | 1.2.0 |

The initial source publication includes the modular controller and workers, English build guides, and separate PlatformIO and Arduino CLI build matrices with flash and RAM reports.
