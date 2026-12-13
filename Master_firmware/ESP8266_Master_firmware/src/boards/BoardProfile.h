#pragma once
#include <Arduino.h>

// The ESP8266 Arduino core (and the PlatformIO manifests) supply these macros.
// Several commercial products share a single build target.
namespace Board {
#if defined(ARDUINO_ESP8266_WEMOS_D1MINI)
constexpr char name[] = "LOLIN D1 R2 / D1 mini";
#elif defined(ARDUINO_ESP8266_NODEMCU_ESP12E)
constexpr char name[] = "NodeMCU 1.0 / V2";
#elif defined(ARDUINO_ESP8266_GENERIC)
constexpr char name[] = "Generic ESP8266";
#elif defined(ARDUINO_ESP8266_ESP12)
constexpr char name[] = "ESP-12E / ESP-12F";
#else
#error "Select LOLIN(WEMOS) D1 R2 & mini, NodeMCU 1.0, or Generic ESP8266 Module (4 MB)."
#endif
}

#if defined(ARDUINO_ESP8266_WEMOS_D1MINI) || defined(ARDUINO_ESP8266_NODEMCU_ESP12E)
#include "DevelopmentBoard.h"
#else
#include "Module.h"
#endif

namespace Board {
// Serial uses GPIO1/3. GPIO6..11 are reserved for flash.
constexpr bool ledAvailable = ledGpio >= 0 && ledGpio <= 16 &&
    ledGpio != 1 && ledGpio != 3 && (ledGpio < 6 || ledGpio > 11);
constexpr bool ledUsable(uint8_t sda, uint8_t scl) {
  return ledAvailable && ledGpio != sda && ledGpio != scl;
}
}
