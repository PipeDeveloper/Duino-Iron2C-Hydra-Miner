#pragma once
#include <Arduino.h>
#include <sdkconfig.h>
#include <soc/soc_caps.h>
#if defined(RGB_BUILTIN)
#include <esp32-hal-rgb-led.h>
#include <esp_arduino_version.h>
#endif

namespace Board {
// Only expose broken-out, output-capable GPIOs away from flash, PSRAM, USB and straps.
#if defined(CONFIG_IDF_TARGET_ESP32S2)
constexpr char name[] = "ESP32-S2 Dev Module / Saola-1";
constexpr uint8_t defaultSda = 8, defaultScl = 9;
constexpr uint8_t busPins[] = {8, 9, 4, 5, 6, 7, 10, 11, 12, 13, 14, 15, 16, 17, 21};
#elif defined(CONFIG_IDF_TARGET_ESP32S3)
constexpr char name[] = "ESP32-S3 Dev Module / DevKitC-1";
constexpr uint8_t defaultSda = 8, defaultScl = 9;
constexpr uint8_t busPins[] = {8, 9, 4, 5, 6, 7, 10, 11, 12, 13, 14, 15, 16, 17, 18, 21};
#elif defined(CONFIG_IDF_TARGET_ESP32C3)
constexpr char name[] = "ESP32-C3 Dev Module / DevKitM-1";
constexpr uint8_t defaultSda = 4, defaultScl = 5;
constexpr uint8_t busPins[] = {4, 5, 0, 1, 3, 6, 7, 10};
#elif defined(CONFIG_IDF_TARGET_ESP32)
#if defined(ARDUINO_NODEMCU_32S) || defined(ARDUINO_NodeMCU_32S)
constexpr char name[] = "NodeMCU-32S";
#elif defined(ARDUINO_VARIANT)
// DOIT and the generic Dev Module use the same ARDUINO_ESP32_DEV board macro.
constexpr const char *name = __builtin_strcmp(ARDUINO_VARIANT, "doitESP32devkitV1") == 0
                            ? "DOIT ESP32 DEVKIT V1" : "ESP32 Dev Module / WROOM-32";
#else
constexpr char name[] = "ESP32 DevKit / WROOM-32";
#endif
constexpr uint8_t defaultSda = 21, defaultScl = 22;
constexpr uint8_t busPins[] = {21, 22, 13, 14, 18, 19, 23, 25, 26, 27, 32, 33};
#else
#error "Select an ESP32, ESP32-S2, ESP32-S3 or ESP32-C3 Wi-Fi development board."
#endif

constexpr bool allows(uint32_t pin, size_t index = 0) {
  return index < sizeof(busPins) && (busPins[index] == pin || allows(pin, index + 1));
}
#if defined(RGB_BUILTIN)
// The Arduino core encodes addressable LEDs as virtual pins on several variants.
constexpr int ledGpio = RGB_BUILTIN >= SOC_GPIO_PIN_COUNT ? RGB_BUILTIN - SOC_GPIO_PIN_COUNT : RGB_BUILTIN;
#elif defined(LED_BUILTIN)
constexpr int ledGpio = LED_BUILTIN;
#else
constexpr int ledGpio = -1;
#endif
constexpr bool ledAvailable = ledGpio >= 0 && ledGpio < SOC_GPIO_PIN_COUNT;
constexpr bool ledUsable(uint8_t sda, uint8_t scl) {
  return ledAvailable && ledGpio != sda && ledGpio != scl;
}
inline void initLed() {
#if !defined(RGB_BUILTIN)
  if (ledAvailable) pinMode(ledGpio, OUTPUT);
#endif
}
inline void writeLed(bool on) {
  if (!ledAvailable) return;
#if defined(RGB_BUILTIN)
  #if ESP_ARDUINO_VERSION_MAJOR >= 3
    rgbLedWrite(ledGpio, 0, on ? 12 : 0, 0);
  #else
    neopixelWrite(ledGpio, 0, on ? 12 : 0, 0);
  #endif
#else
  digitalWrite(ledGpio, on ? HIGH : LOW);
#endif
}
}
