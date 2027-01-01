// PlatformIO compiles this entry point. Arduino IDE and Arduino CLI use the
// original sketch directories directly, keeping a single setup()/loop() pair.
#include <Arduino.h>
#if defined(ARDUINO_ARCH_ESP8266)
#include "../Master_firmware/ESP8266_Master_firmware/ESP8266_Master_firmware.ino"
#elif defined(ARDUINO_ARCH_ESP32)
#include "../Master_firmware/ESP32_Master_firmware/ESP32_Master_firmware.ino"
#elif defined(__LGT8FX8P__)
#include "../Worker_firmware/LGT8F328P_Worker_firmware/LGT8F328P_Worker_firmware.ino"
#elif defined(__AVR_ATmega8__) || defined(__AVR_ATmega8A__)
#include "../Worker_firmware/ATmega8_Worker_firmware/ATmega8_Worker_firmware.ino"
#else
#error "Select an ESP8266 or ESP32 master, or an LGT8F328P worker. ATmega assembly workers use their own entry points."
#endif
