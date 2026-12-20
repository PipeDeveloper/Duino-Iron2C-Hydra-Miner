// PlatformIO compiles this entry point. Arduino IDE and Arduino CLI use the
// original sketch directories directly, keeping a single setup()/loop() pair.
#include <Arduino.h>
#if defined(ARDUINO_ARCH_ESP8266)
#include "../Master_firmware/ESP8266_Master_firmware/ESP8266_Master_firmware.ino"
#elif defined(ARDUINO_ARCH_ESP32)
#include "../Master_firmware/ESP32_Master_firmware/ESP32_Master_firmware.ino"
#elif defined(__AVR_ATmega168__) || defined(__AVR_ATmega168A__) || \
      defined(__AVR_ATmega168P__) || defined(__AVR_ATmega168PA__)
#include "../Worker_firmware/ATmega168_Worker_firmware/ATmega168_Worker_firmware.ino"
#elif defined(__AVR_ATmega328P__)
#include "../Worker_firmware/ATmega328P_Worker_firmware/ATmega328P_Worker_firmware.ino"
#elif defined(__AVR_ATmega8__) || defined(__AVR_ATmega8A__)
#include "../Worker_firmware/ATmega8_Worker_firmware/ATmega8_Worker_firmware.ino"
#else
#error "Choose an ESP8266/ESP32 master, worker (ATmega8), worker168, worker168p, or worker328p environment."
#endif
