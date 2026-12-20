# Third-party notices

| Component | How Hydra uses it | Upstream terms |
| --- | --- | --- |
| Duino-Coin Arduino code | The workers include adaptations of DUCO-S1A and AVR rotations. | [MIT notice shipped with this source](../LICENSE-Duino-Coin.txt), copyright Robert Piotrowski. |
| ESP8266 Arduino Core 3.1.2 | The master links the core and its Wi-Fi, web, LittleFS, BearSSL and update components. The build tools install these packages. | [Core license (LGPL 2.1)](https://github.com/esp8266/Arduino/blob/3.1.2/LICENSE). Individual libraries and the bundled Espressif SDK have their own notices. |
| Arduino-ESP32 | The ESP32 build uses the Espressif Arduino core, Wi-Fi, web server, NVS, TLS and OTA libraries. | [3.3.12 for Arduino IDE/CLI](https://github.com/espressif/arduino-esp32/tree/3.3.12) and [2.0.17 for PlatformIO](https://github.com/espressif/arduino-esp32/tree/2.0.17). See the core and bundled libraries for their license notices. |
| MiniCore 3.1.3 | AVR board definitions, runtime libraries and optional bootloader. | [MiniCore license file](https://github.com/MCUdude/MiniCore/blob/v3.1.3/LICENSE) includes GPL v2 and LGPL v2.1 terms for the respective components. See individual source notices. |
| Arduino AVR Boards | The additional Arduino Uno profile builds the ATmega328P worker against the official AVR core. | [Arduino AVR core notice](https://github.com/arduino/ArduinoCore-avr/blob/1.8.6/cores/arduino/Arduino.h) (LGPL 2.1 or later). |
| ArduinoJson 7.4.3 | Both masters parse pool selector responses with this library. The ESP32 includes the [official single header](https://github.com/bblanchon/ArduinoJson/releases/tag/v7.4.3) and [MIT notice](../Master_firmware/ESP32_Master_firmware/src/third_party/ArduinoJson/LICENSE.txt). | [ArduinoJson MIT license](https://github.com/bblanchon/ArduinoJson/blob/v7.4.3/LICENSE.txt). |

The public root keys in the master authenticate the pool selector. The build tools install the toolchains and Arduino frameworks. The ESP8266 build also installs ArduinoJson separately. The upstream Duino-Coin notice covers its attributed code. The project README lists the reference mining implementations.
