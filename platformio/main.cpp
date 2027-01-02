// The root PlatformIO project uses this file to compile the selected Arduino sketch.
// ATmega and ATtiny workers define main() in assembly and skip this file.
#include <Arduino.h>

#if defined(ARDUINO_ARCH_ESP8266)
#include "../Master_firmware/ESP8266_Master_firmware/ESP8266_Master_firmware.ino"
#elif defined(ARDUINO_ARCH_ESP32)
#include "../Master_firmware/ESP32_Master_firmware/ESP32_Master_firmware.ino"
#elif defined(__LGT8FX8P__)
#include "../Worker_firmware/LGT8F328P_Worker_firmware/LGT8F328P_Worker_firmware.ino"
#else
#error "Check build_src_filter in platformio.ini. This file supports only ESP8266 and ESP32 masters and the LGT8F328P worker."
#endif
