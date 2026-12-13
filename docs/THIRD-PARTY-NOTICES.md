# Third-party notices

| Component | How Hydra uses it | Upstream terms |
| --- | --- | --- |
| Duino-Coin Arduino code | The workers include adaptations of DUCO-S1A and AVR rotations. | [MIT notice shipped with this source](../LICENSE-Duino-Coin.txt), copyright Robert Piotrowski. |
| ESP8266 Arduino Core 3.1.2 | The master links the core and its Wi-Fi, web, LittleFS, BearSSL and update components. The build tools install these packages. | [Core license (LGPL 2.1)](https://github.com/esp8266/Arduino/blob/3.1.2/LICENSE). Individual libraries and the bundled Espressif SDK have their own notices. |
| MiniCore 3.1.3 | AVR board definitions, runtime libraries and optional bootloader. | [MiniCore license file](https://github.com/MCUdude/MiniCore/blob/v3.1.3/LICENSE) includes GPL v2 and LGPL v2.1 terms for the respective components. See individual source notices. |
| Arduino AVR Boards | The additional Arduino Uno profile builds the ATmega328P worker against the official AVR core. | [Arduino AVR core notice](https://github.com/arduino/ArduinoCore-avr/blob/1.8.6/cores/arduino/Arduino.h) (LGPL 2.1 or later). |
| ArduinoJson 7.4.3 | The master uses the library to parse pool selector responses. | [ArduinoJson MIT license](https://github.com/bblanchon/ArduinoJson/blob/v7.4.3/LICENSE.txt). |

The public root keys in the master authenticate the pool selector. The build downloads the toolchains, Arduino frameworks and ArduinoJson separately. The upstream Duino-Coin notice covers its attributed code. The project README lists the reference mining implementations.
