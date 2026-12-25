# Changelog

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
