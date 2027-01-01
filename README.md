# Duino Iron2C Hydra Miner

<p align="center"><img src="docs/LogoGithub.svg" width="225" alt="Duino Iron2C Hydra Miner"></p>

[![PlatformIO Build Status](https://github.com/PipeDeveloper/Duino-Iron2C-Hydra-Miner/actions/workflows/platformio-build.yml/badge.svg?branch=main)](https://github.com/PipeDeveloper/Duino-Iron2C-Hydra-Miner/actions/workflows/platformio-build.yml)
[![Arduino CLI Build Status](https://github.com/PipeDeveloper/Duino-Iron2C-Hydra-Miner/actions/workflows/arduino-build.yml/badge.svg?branch=main)](https://github.com/PipeDeveloper/Duino-Iron2C-Hydra-Miner/actions/workflows/arduino-build.yml)
[![Latest Release](https://img.shields.io/github/v/release/PipeDeveloper/Duino-Iron2C-Hydra-Miner?label=Latest%20Release&color=D4AF5A)](https://github.com/PipeDeveloper/Duino-Iron2C-Hydra-Miner/releases)


An ESP8266 with 4 MB of flash or an ESP32 connects up to 36 AVR workers to [Duino-Coin](https://duinocoin.com/). The master obtains jobs over Wi-Fi, sends them to the workers over I²C, and submits solutions to the pool. Each worker runs DUCO-S1A independently. ATmega8, ATmega168-family, ATmega328-family and LGT8F328P chips can share the same bus.

The LOLIN (WEMOS) D1 mini is the reference master. The same sketch also targets D1 R2, NodeMCU 1.0/V2, ESP-12E, ESP-12F and generic 4 MB ESP8266 modules. The [master board table](Master_firmware/ESP8266_Master_firmware/README.md#supported-boards) lists the corresponding Arduino IDE selections and PlatformIO environments.

[Arduino IDE](#build-with-arduino-ide) · [PlatformIO](#build-with-platformio) · [Worker flash and benchmarks](Worker_firmware/README.md#program-flash-and-hashrate) · [First installation](#first-installation) · [Hardware](#hardware) · [Troubleshooting](#troubleshooting) · [Changelog](CHANGELOG.md)

## ESP32 master firmware

The ESP32 master runs firmware **1.1.3**, with a DevKit V1 / WROOM-32 reference profile (SDA GPIO21, SCL GPIO22). Its [board table and first-test guide](Master_firmware/ESP32_Master_firmware/README.md) cover six build environments, Arduino IDE and PlatformIO. The ESP32 sketch includes its own [web assets](Master_firmware/ESP32_Master_firmware/web) and ArduinoJson header. Both CI workflows include the ESP32 DevKit V1 reference board.

## Choose a firmware

| Module and build guide | Initial version | Arduino sketch | When to install |
| --- | --- | --- | --- |
| [ESP8266 master](Master_firmware/ESP8266_Master_firmware/README.md) | 1.1.3 | [ESP8266_Master_firmware.ino](Master_firmware/ESP8266_Master_firmware/ESP8266_Master_firmware.ino) | Install once over USB. Use the web updater for later controller releases. |
| [ESP32 master](Master_firmware/ESP32_Master_firmware/README.md) | 1.1.3 | [ESP32_Master_firmware.ino](Master_firmware/ESP32_Master_firmware/ESP32_Master_firmware.ino) | Upload by USB for the first hardware test. |
| [ATmega8 worker](Worker_firmware/ATmega8_Worker_firmware/README.md) | 1.2.0 | [ATmega8_Worker_firmware.ino](Worker_firmware/ATmega8_Worker_firmware/ATmega8_Worker_firmware.ino) | Program each AVR by UART or ISP. Assign a different I²C address to every chip. |
| [ATmega168 / 168A / 168P / 168PA worker](Worker_firmware/ATmega168_Worker_firmware/README.md) | 1.2.0 | [ATmega168_Worker_firmware.ino](Worker_firmware/ATmega168_Worker_firmware/ATmega168_Worker_firmware.ino) | Select MiniCore → ATmega168 and the variant printed on the MCU. |
| [ATmega328 family worker](Worker_firmware/ATmega328P_Worker_firmware/README.md) | 1.3.1 | [ATmega328P_Worker_firmware.ino](Worker_firmware/ATmega328P_Worker_firmware/ATmega328P_Worker_firmware.ino) | Supports 328, 328P, 328PB, Uno R3 and classic Nano. Select a free slot in the shared W01–W36 range. |
| [LGT8F328P worker](Worker_firmware/LGT8F328P_Worker_firmware/README.md) | 1.1.0 | [LGT8F328P_Worker_firmware.ino](Worker_firmware/LGT8F328P_Worker_firmware/LGT8F328P_Worker_firmware.ino) | LGT8fx Boards, internal 32 MHz, divider 1 (default) or 2 and 1 KB E2PROM. |

The controller sketches live under `Master_firmware/`. The AVR sketches are under `Worker_firmware/` and use I²C protocol v1.

## Build Status

GitHub Actions compiles the source on pushes and pull requests to `main` that affect firmware or its build configuration. Documentation-only changes skip CI. Both workflows can also be started from the **Actions** tab. Open a matrix job for tool output and memory usage. The release badge tracks published GitHub Releases.

| Target | PlatformIO environments | Arduino CLI board profiles |
| --- | --- | --- |
| LOLIN D1 mini and D1 R2 | `wemos_d1_mini`, `wemos_d1_r2` | ESP8266 Core · D1 R2 & mini |
| NodeMCU 1.0 and V2 | `nodemcu_v1`, `nodemcu_v2` | ESP8266 Core · NodeMCU 1.0 |
| ESP-12E, ESP-12F and generic ESP8266 (4 MB) | `esp12e`, `esp12f`, `generic_esp8266_4mb` | ESP8266 Core · Generic 4 MB, DIO at 40 MHz |
| ESP32 DevKit V1 | `esp32_devkit_v1` | Espressif 3.3.12 · DOIT ESP32 DEVKIT V1 |
| LGT8F328P | `worker_lgt8f328p_32`, `worker_lgt8f328p_16` | LGT8fx Boards 3.4.0 · LQFP32, 32 or 16 MHz |
| ATmega8 / 8A | `worker` (16 MHz), `worker_atmega8_8` (8 MHz) | MiniCore · external 16 MHz/UART and internal 8 MHz/ISP |
| ATmega168 / 168A and ATmega168P / 168PA | `worker168`, `worker168p`, `worker168_8`, `worker168p_8` | MiniCore · both variants at external 16 MHz/UART0 and internal 8 MHz/ISP |
| ATmega328 / 328A, 328P / 328PA and 328PB | `worker328`, `worker328p`, `worker328pb` and their `_8` variants | MiniCore · external 16 MHz with UART0 or internal 8 MHz with ISP |
| Uno R3 and classic Nano | `worker_uno`, `worker_nano`, `worker_nano_old` | Arduino AVR Boards · Uno, Nano Optiboot and Nano Old Bootloader at 16 MHz |

## First installation

1. Extract the project. Each module contains its own source files, build settings and instructions for Arduino IDE, Arduino CLI and PlatformIO. Keep each sketch inside its matching folder.
2. [Build the controller](Master_firmware/ESP8266_Master_firmware/README.md#arduino-ide). The D1 mini is the reference board. The supplied build starts with 12 slots, GPIO4 for SDA, GPIO5 for SCL and the OLED off. These settings can be changed in the web interface.
3. Program one [LGT8F328P](Worker_firmware/LGT8F328P_Worker_firmware/README.md#arduino-ide), [ATmega8](Worker_firmware/ATmega8_Worker_firmware/README.md#arduino-ide), [ATmega168](Worker_firmware/ATmega168_Worker_firmware/README.md#arduino-ide) or [ATmega328P](Worker_firmware/ATmega328P_Worker_firmware/README.md#arduino-ide) worker. If the entire bus is already populated and you cannot isolate blank chips, use [fixed slots](Worker_firmware/ATmega8_Worker_firmware/README.md#worker-addresses).
4. On first boot, join the **I2C Hydra Miner** access point and open `http://192.168.4.1/settings`. [Set up Wi-Fi and your account](Master_firmware/ESP8266_Master_firmware/README.md#first-boot). The public source ships with blank Wi-Fi and account fields. Start in **Local diagnostics**, verify one worker, then add the rest.
5. Select **Mining Settings → Mining → Operating mode → Mine in pool** and click **Save and restart**. Check the first accepted share in **Console**.

> **Network access.** The setup access point is open by default. Anyone who can reach the HTTP dashboard can change the configuration or install firmware. Use a trusted, isolated network and keep the dashboard off the public Internet. Settings are stored in the controller flash. The pool selector uses HTTPS and mining sessions use plain TCP.

## Web interface

The obsidian and metallic gold interface uses the [embedded Hydra logo](Master_firmware/ESP8266_Master_firmware/web/hydra.svg) and [shared stylesheet](Master_firmware/ESP8266_Master_firmware/web/hydra.css). Gold marks I²C addresses and hashrates. Each worker state has a text label and a color. Green indicates active work, yellow indicates a pending operation and red identifies a fault. On narrow screens each table row becomes a compact worker summary.

English is the default. Select **Español** in the navigation bar on any page. This changes labels, numbers, diagnostics and console messages immediately. The browser remembers the selection separately for each address. Opening the same device through its IP and its `.local` name may require selecting the language twice.

| Page | Path | What to check |
| --- | --- | --- |
| Dashboard | `/` | Detected workers, per-chip speed, cycle times and pool counters |
| Console | `/console` | Pool decisions, job difficulty, round-trip time and 30-second summaries |
| Settings | `/settings` | Wi-Fi, DUCO account, mode, pool node, slot count, individual switches, aliases and OLED |
| Settings → Firmware Update | `/firmware` | Installed controller version and the application image to upload |

The controller streams precompressed web files from flash. Your browser decompresses them. The firmware includes everything needed for the interface, even when connected directly to the setup access point. English uses the built-in page text. Spanish loads one optional dictionary from flash. Switching language leaves mining sessions, the current form and the saved device configuration untouched. The [controller guide](Master_firmware/ESP8266_Master_firmware/README.md#language-and-compatibility) explains serial commands and compatibility.

## Expanding the rig

Choose **Settings → Mining Settings → Workers → Worker count** and select the highest slot in use. For a board with W01, W02 and W04, select 4 and disable W03. Click **Save and restart**. Each enabled slot needs its own [AVR address](Worker_firmware/ATmega8_Worker_firmware/README.md#worker-addresses). W01–W32 use `0x10`–`0x2F`, W33–W36 use `0x31`–`0x34` and `0x30` remains reserved for assignment.

The firmware supports 36 slots. The reference hardware has 12. Expand in stages and check free heap, I²C recoveries and pool responses after each change. See the [controller guide](Master_firmware/ESP8266_Master_firmware/README.md#worker-slots) for limits and diagnostics.

An optional [SSD1306 display](Master_firmware/ESP8266_Master_firmware/README.md#oled-display) shares the bus. It shows Wi-Fi signal, worker and AP client counts, both network names and IPv4 addresses, and total H/s every 1–5 seconds (default 5). The terminal-style console uses a black background and color-coded entries.

Under **Settings → Network Settings**, configure both Wi-Fi interfaces. The setup AP defaults to **I2C Hydra Miner**, gateway 192.168.4.1 and channel 6. You can edit all three values and set an AP password. **Always Active** keeps the setup AP available while the controller is connected to the router. Otherwise the AP provides automatic recovery after 30 seconds offline.

Open **Information** in the Settings sidebar for board, network, OLED and detected I²C device details. **Reboot & Restore** at the bottom restarts the controller or restores its factory settings.

**General Settings** can enable the built-in Wi-Fi status LED and sets the network hostname (default `i2c-hydra-miner`) and the shared [I²C bus pins](Master_firmware/ESP8266_Master_firmware/README.md#i2c-bus-pins) for the workers and OLED. The **Rig Name** under **Mining Settings → Workers** prefixes the worker aliases in the pool dashboard. **Mining Settings** holds the account, mining mode and workers. The OLED is under **Other Settings**. Each section saves independently.

## Hardware

| Signal | Wemos D1 mini, factory pins | ATmega8 / ATmega8A / ATmega168 family / ATmega328 family |
| --- | --- | --- |
| SDA | D2 / GPIO4 | PC4 / SDA |
| SCL | D1 / GPIO5 | PC5 / SCL |
| Reference | GND | GND |
| Indicator LED | Optional Wi-Fi connection indicator | `LED_BUILTIN`, active high by default |

Use a shared ground and I²C pull-ups compatible with the **3.3 V** Wemos GPIOs. Check the AVR operating voltage, clock and logic thresholds for your board. Use bidirectional level translation when required. The default bus frequency is 100 kHz.

You will need a USB data cable for a development board or a 3.3 V USB–UART adapter for a bare module and either a compatible serial bootloader and USB-to-UART adapter or an ISP programmer for the AVR. Identify the AVR clock source before choosing a build. The worker guide covers an external 16 MHz clock and the internal 8 MHz oscillator.

## Build with Arduino IDE

Open the `.ino` file for the target in the firmware table above. For the ESP8266 master, install **esp8266 by ESP8266 Community 3.1.2** and **ArduinoJson 7.4.3**. Select your board, CPU at **80 MHz**, and the **4 MB flash / 1 MB filesystem** layout. For a bare module select **Generic ESP8266 Module**, DIO and a 40 MHz flash clock. Choose the serial port and click **Verify** to compile, then **Upload** to program the board. For later master updates use **Settings → Firmware Update** with the application image for the same board and flash layout.

For the ESP32 master, use **esp32 by Espressif Systems 3.3.12**, open its sketch and choose the matching [board and partition scheme](Master_firmware/ESP32_Master_firmware/README.md#arduino-ide). Core **4.0.0** is an alternative. See the [Windows path workaround](Master_firmware/ESP32_Master_firmware/README.md#alternative-core-400-on-windows) if pre-linking fails. Both **DOIT ESP32 DEVKIT V1** and **NodeMCU-32S** use GPIO21 for SDA and GPIO22 for SCL.

For a worker, install **MiniCore 3.1.3**, open its sketch and select the target MCU, variant, and clock used on the PCB. Click **Verify** to compile and see flash usage. The [worker guide](Worker_firmware/README.md#arduino-ide) lists the exact IDE selections and serial or ISP upload steps.

## Build with PlatformIO

Open the directory containing [platformio.ini](platformio.ini) in **VS Code with PlatformIO IDE**, or use [PlatformIO Core](https://docs.platformio.org/en/latest/core/installation/index.html) from a terminal. PlatformIO downloads its own packages. From the project root, `pio run` selects the reference D1 mini. The [master board table](Master_firmware/ESP8266_Master_firmware/README.md#supported-boards) maps all seven environment names to the corresponding Arduino IDE selections and PlatformIO board IDs. Select **Project Tasks → environment → Build / Upload** or use `-e` from the terminal.

~~~sh
pio run
pio run -e wemos_d1_mini
pio run -e esp32_devkit_v1
pio run -e nodemcu_v2 -t upload --upload-port COM5
pio run -e worker
pio run -e worker_atmega8_8
pio run -e worker168
pio run -e worker168p
pio run -e worker168_8
pio run -e worker168p_8
pio run -e worker328p
pio run -e worker_lgt8f328p_32
pio run -e worker_lgt8f328p_16
~~~

For the [LGT8F328P](Worker_firmware/LGT8F328P_Worker_firmware/README.md), use LGT8fx Boards 3.4.0 and 1 KB E2PROM. Select divider 1 for 32 MHz or 2 for 16 MHz. Update both the master and worker for identification at 16 MHz.

For AVR targets, select the environment for the MCU fitted to the PCB. The standalone ATmega profiles use USBasp. Uno and Nano profiles upload through the serial bootloader. Match the Nano profile to the installed bootloader before uploading.

The root [configuration](platformio.ini) imports the shared ESP8266 and ESP32 environment definitions and the ATmega and LGT worker configurations. The [ATmega8](Worker_firmware/ATmega8_Worker_firmware/worker_twi.S), [ATmega168 family](Worker_firmware/ATmega168_Worker_firmware/worker_twi.S) and [ATmega328 family](Worker_firmware/ATmega328P_Worker_firmware/worker_twi.S) supply their own assembly entry points. The other root profiles use [platformio/main.cpp](platformio/main.cpp). Each folder can also be opened separately in PlatformIO. Output paths are relative to the directory from which you build.

| Environment | Main setting | Image |
| --- | --- | --- |
| `wemos_d1_mini` (reference) | 4 MB flash with 1 MB LittleFS | `.pio/build/wemos_d1_mini/firmware.bin` |
| `worker` | ATmega8 at 16 MHz, USBasp (CI alias) | `.pio/build/worker/firmware.hex` |
| `worker_atmega8_16` | ATmega8 at 16 MHz external, USBasp | `.pio/build/worker_atmega8_16/firmware.hex` |
| `worker_atmega8_8` | ATmega8 at 8 MHz internal, USBasp | `.pio/build/worker_atmega8_8/firmware.hex` |
| `worker168` | ATmega168 / 168A at 16 MHz, USBasp | `.pio/build/worker168/firmware.hex` |
| `worker168p` | ATmega168P / 168PA at 16 MHz, USBasp | `.pio/build/worker168p/firmware.hex` |
| `worker168_8` | ATmega168 / 168A at 8 MHz, USBasp | `.pio/build/worker168_8/firmware.hex` |
| `worker168p_8` | ATmega168P / 168PA at 8 MHz, USBasp | `.pio/build/worker168p_8/firmware.hex` |
| `worker328p` | ATmega328P at 16 MHz, USBasp | `.pio/build/worker328p/firmware.hex` |

For the [ATmega8](Worker_firmware/ATmega8_Worker_firmware/README.md#platformio), select the profile matching the oscillator and fuses. The `worker` alias and `worker_atmega8_16` use the same settings. For the [ATmega168 family](Worker_firmware/ATmega168_Worker_firmware/README.md#platformio), select the matching chip variant and use the `_8` suffix for the internal 8 MHz oscillator. The [ATmega328 family guide](Worker_firmware/ATmega328P_Worker_firmware/README.md#platformio) lists all nine profiles and their watchdog settings. Review the [addressing procedure](Worker_firmware/ATmega8_Worker_firmware/README.md#worker-addresses) before programming multiple chips.

## Verify operation

- **Local test.** In **Local diagnostics**, the first known answer is nonce 50, followed by repeated jobs with nonce 1000. Look for `OK nonce=1000` on the controller serial monitor. The share counters stay at zero. Switch back to **Mine in pool** and save when finished.
- **Pool mining.** Check **Dashboard** for a node and active workers. Open **Console** for the pool verdict. `GOOD` and `BLOCK` increment accepted shares. `BAD` increments rejected shares and shows the requested profile and a reason when the node provides one.
- **LEDs.** Each AVR flashes twice at boot and once when the controller reads a complete solution. Pool confirmation arrives later. To drive an active-low LED, set `LED_ACTIVE_LOW` to `1` in the worker configuration.
- **Timing.** `Compute` measures AVR compute time. `AVR idle` measures the idle interval before the next job. `RTT` measures the wait for pool feedback. The dashboard computes H/s from candidates tested, including nonce zero, divided by AVR compute time.

The reference board uses `INITIAL_ATMEGA8_HPS = 710.0f` to request the initial `ARM` difficulty profile. This is a pool profile label. After a calculation lasting at least 100 ms, the controller uses the measured rate for that slot. If your hardware runs at a different speed, use the local test to choose an appropriate starting estimate.

## Troubleshooting

| Symptom | What to check |
| --- | --- |
| `ArduinoJson.h` missing or `JsonDocument` fails to compile | For ESP8266, install ArduinoJson 7.4.3. For ESP32, extract the complete sketch including `src/third_party/ArduinoJson/` and open the new copy. |
| `0/12` detected or `UNASSIGNED` | Run `scan`. Confirm the slot range, unique addresses, shared ground and the SDA/SCL mapping. |
| `SCL low` or `SDA low` | Inspect the named line, pull-ups and supply levels. The controller retries bus recovery automatically. |
| Missing dashboard after saving | Rejoin the router network and read the IP at 115200 baud. |
| `Settings storage unavailable` | Verify the 4 MB / 1 MB filesystem layout. Use the same partition layout when updating. |
| Pool selection stalls | Check DNS, NTP and access to [getPool](https://server.duinocoin.com/getPool). For manual selection enter the returned host and TCP port under **Pool node**. Clear the host to return to automatic selection. |
| Hashrate looks wrong or LED timing is off | Check the oscillator and AVR fuses against the build clock. Run the local test on one worker. |
| A share is rejected | Read **Console** for the worker, profile, difficulty and node message. Capture the first rejection before the 64-event device history rolls over. |

## Source and attribution

See [Third-party notices](docs/THIRD-PARTY-NOTICES.md) for bundled code, external build dependencies and upstream license terms.

The [controller](Master_firmware/ESP8266_Master_firmware/Bus.h), [ATmega8](Worker_firmware/ATmega8_Worker_firmware/Bus.h), [ATmega168](Worker_firmware/ATmega168_Worker_firmware/Bus.h) and [ATmega328P](Worker_firmware/ATmega328P_Worker_firmware/Bus.h) protocol headers describe the same wire format and let each sketch build independently. Keep them in sync if you change the packet format. On detection, the master requests the [13-byte identification reply](Worker_firmware/ATmega8_Worker_firmware/README.md#get_device_info-i²c-v1-extension) and caches the MCU model and worker firmware version for the dashboard. A worker with an unrecognized signature or without identification support appears as **Unknown AVR**. All worker firmwares use the same job and status frames. A job travels in three CRC-8 protected frames of 28, 24 and 24 bytes. Each status reply is 19 bytes and includes the job ID.

The DUCO-S1A implementation and AVR rotations come from [Duino-Coin Arduino_Code](https://github.com/duino-coin/duino-coin/tree/master/Arduino_Code). The upstream [MIT license notice](LICENSE-Duino-Coin.txt) accompanies that code. Pool communication follows the [official AVR miner](https://github.com/duino-coin/duino-coin/blob/master/AVR_Miner.py). The multi-worker design draws on [DuinoCoinI2C](https://github.com/JK-Rolling/DuinoCoinI2C) and [DuinoI2C_ESP](https://github.com/JK-Rolling/DuinoI2C_ESP). The legacy slot convention comes from [Tiny Slave](https://github.com/ricaun/DuinoCoinI2C/tree/main/DuinoCoin_Tiny_Slave).

Board documentation · [ESP8266 Arduino Core](https://arduino-esp8266.readthedocs.io/en/3.1.2/installing.html) · [MiniCore](https://github.com/MCUdude/MiniCore) · [PlatformIO D1 mini](https://docs.platformio.org/en/latest/boards/espressif8266/d1_mini.html) · [PlatformIO ATmega8](https://docs.platformio.org/en/latest/boards/atmelavr/ATmega8.html)

## ❤️ Support the Project

Duino Iron2C Hydra Miner is an independent, open-source project developed with a passion for electronics, embedded systems, and distributed cryptocurrency mining.

If you enjoy this project and would like to support its continued development, consider making a donation. Your contributions help fund hardware, electronic components, testing, firmware improvements, and future development.

Every contribution, no matter how small, is greatly appreciated!

### ☕ Ko-fi

Support the project by buying me a coffee.

[![ko-fi](https://ko-fi.com/img/githubbutton_sm.svg)](https://ko-fi.com/F2F2H3DIL)

### 🪙 Cryptocurrency Donations

You can also support the project by sending cryptocurrency to the following Binance deposit addresses:

| Cryptocurrency | Network | Wallet Address |
| --- | --- | --- |
| Bitcoin (BTC) | Bitcoin | `1D3Sc6UfAWggo9K2o16Fms7vxikJWdgdPD` |
| Litecoin (LTC) | Litecoin | `LMwwcq3URqZF9tTAnY9aLGNm44TGr66hz4` |
| Ethereum (ETH) | Ethereum (ERC20) | `0xd85787541e9b916d437892f114c1ee76ecbdb82d` |
| Dogecoin (DOGE) | Dogecoin | `DFfd96nsjchZV9dGV7ZuJTt5csL3GoFVSf` |
| Bitcoin (BTC) | BNB Smart Chain (BEP20) | `0xd85787541e9b916d437892f114c1ee76ecbdb82d` |
| Litecoin (LTC) | BNB Smart Chain (BEP20) | `0xd85787541e9b916d437892f114c1ee76ecbdb82d` |
| Ethereum (ETH) | BNB Smart Chain (BEP20) | `0xd85787541e9b916d437892f114c1ee76ecbdb82d` |
| Dogecoin (DOGE) | BNB Smart Chain (BEP20) | `0xd85787541e9b916d437892f114c1ee76ecbdb82d` |
| BNB (BNB) | BNB Smart Chain (BEP20) | `0xd85787541e9b916d437892f114c1ee76ecbdb82d` |

**Important:** Always verify the wallet address and select the correct blockchain network before sending a donation.

### ⭐ Other Ways to Support

If you are unable to donate, you can still support the project by:

- Starring this repository on GitHub.
- Reporting bugs and suggesting improvements.
- Contributing code or documentation.
- Sharing the project with the Duino-Coin community.
- Building your own Hydra Miner and sharing your results.

Thank you for supporting open-source development.

**One Master. Many Heads.** _Feed the Hydra!_ 🐉
