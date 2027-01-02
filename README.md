# Duino Iron2C Hydra Miner

<p align="center"><img src="docs/LogoGithub.svg" width="225" alt="Duino Iron2C Hydra Miner"></p>

[![PlatformIO Build Status](https://github.com/PipeDeveloper/Duino-Iron2C-Hydra-Miner/actions/workflows/platformio-build.yml/badge.svg?branch=main)](https://github.com/PipeDeveloper/Duino-Iron2C-Hydra-Miner/actions/workflows/platformio-build.yml)
[![Arduino CLI Build Status](https://github.com/PipeDeveloper/Duino-Iron2C-Hydra-Miner/actions/workflows/arduino-build.yml/badge.svg?branch=main)](https://github.com/PipeDeveloper/Duino-Iron2C-Hydra-Miner/actions/workflows/arduino-build.yml)
[![Latest Release](https://img.shields.io/github/v/release/PipeDeveloper/Duino-Iron2C-Hydra-Miner?label=Latest%20Release&color=D4AF5A)](https://github.com/PipeDeveloper/Duino-Iron2C-Hydra-Miner/releases)

One ESP8266 or ESP32 master connects up to 36 workers to [Duino-Coin](https://duinocoin.com/). The master requests jobs over Wi-Fi, distributes them over I²C, and submits the solutions to the pool. Each worker runs DUCO-S1A independently.

[Choose a firmware](#choose-a-firmware) · [Worker flash and benchmarks](Worker_firmware/README.md#program-flash-and-hashrate) · [First installation](#first-installation) · [Hardware](#hardware) · [Troubleshooting](#troubleshooting) · [Changelog](CHANGELOG.md)

## Choose a firmware

### Master

Choose one master for the rig. The pins below apply to the reference boards. The PlatformIO defaults apply when you open each master folder. The repository root defaults to the ESP8266 D1 mini.

| Platform and build guide | Firmware | Reference board | SDA / SCL | PlatformIO environment | Arduino sketch |
| --- | --- | --- | --- | --- | --- |
| [ESP8266](Master_firmware/ESP8266_Master_firmware/README.md) | 1.0.0 | LOLIN (WEMOS) D1 mini, 4 MB | GPIO4 / GPIO5 | `master_esp8266_wemos_d1_mini`<br>[All 7 profiles](Master_firmware/ESP8266_Master_firmware/README.md#supported-boards) | [ESP8266_Master_firmware.ino](Master_firmware/ESP8266_Master_firmware/ESP8266_Master_firmware.ino) |
| [ESP32](Master_firmware/ESP32_Master_firmware/README.md) | 1.0.0 | DOIT DevKit V1, WROOM-32 | GPIO21 / GPIO22 | `master_esp32_devkit_v1`<br>[All 6 profiles](Master_firmware/ESP32_Master_firmware/README.md#supported-boards) | [ESP32_Master_firmware.ino](Master_firmware/ESP32_Master_firmware/ESP32_Master_firmware.ino) |

### Workers

Choose the firmware for each chip and assign it a unique slot from W01 to W36. All five families use Hydra I²C protocol v1 and can share the same bus.

| Worker and build guide | Firmware | Supported clocks | Arduino sketch |
| --- | --- | --- | --- |
| [ATmega8 family](Worker_firmware/ATmega8_Worker_firmware/README.md) | 1.2.0 | 8 or 16 MHz | [ATmega8_Worker_firmware.ino](Worker_firmware/ATmega8_Worker_firmware/ATmega8_Worker_firmware.ino) |
| [ATmega168 family](Worker_firmware/ATmega168_Worker_firmware/README.md) | 1.2.0 | 8 or 16 MHz | [ATmega168_Worker_firmware.ino](Worker_firmware/ATmega168_Worker_firmware/ATmega168_Worker_firmware.ino) |
| [ATmega328 family](Worker_firmware/ATmega328P_Worker_firmware/README.md) | 1.3.1 | 8 or 16 MHz | [ATmega328P_Worker_firmware.ino](Worker_firmware/ATmega328P_Worker_firmware/ATmega328P_Worker_firmware.ino) |
| [LGT8F328P](Worker_firmware/LGT8F328P_Worker_firmware/README.md) | 1.1.0 | 16 or 32 MHz | [LGT8F328P_Worker_firmware.ino](Worker_firmware/LGT8F328P_Worker_firmware/LGT8F328P_Worker_firmware.ino) |
| [ATtiny25 / 45 / 85](Worker_firmware/ATtiny25-45-85_Worker_firmware/README.md) | 1.0.0 | 16 or 16.5 MHz | [ATtiny25-45-85_Worker_firmware.ino](Worker_firmware/ATtiny25-45-85_Worker_firmware/ATtiny25-45-85_Worker_firmware.ino) |

The Uno R3 and classic Nano use the ATmega328 family firmware at 16 MHz. See the [worker comparison](Worker_firmware/README.md#program-flash-and-hashrate) for flash usage, SRAM, and hashrate.

## First installation

1. Extract the project and keep each sketch in its matching folder. Choose the [ESP8266 guide](Master_firmware/ESP8266_Master_firmware/README.md) or the [ESP32 guide](Master_firmware/ESP32_Master_firmware/README.md). Select the exact board and flash layout before uploading the master over USB.
2. Choose the [worker guide](#workers) for your ATmega, LGT8F328P, or ATtiny25/45/85. Match the clock and programmer to the chip and upload the sketch. Each worker needs a unique slot. With `WORKER_SLOT 0`, connect only one unassigned chip at a time. To set the slot before installation, use a fixed value from 1 to 36 in that worker's `Config.h`.
3. With power disconnected, wire SDA, SCL, and ground as shown under [Hardware](#hardware). Power up the rig and open the master's serial monitor at **115200 baud** with a newline terminator. Run `scan`. If the only unassigned worker appears at `0x30` and W01 is free, send `assign 1` and then `scan`. W01 should appear at `0x10`.
4. On a new master, join **I2C Hydra Miner** and open [Settings](http://192.168.4.1/settings). Configure **Network Settings → Wi-Fi Network** and reconnect at the IP shown on the serial monitor. See [ESP8266 first boot](Master_firmware/ESP8266_Master_firmware/README.md#first-boot) or [ESP32 first boot](Master_firmware/ESP32_Master_firmware/README.md#first-boot).
5. In **Mining Settings**, enable the assigned slots under **Workers**. Select **Local diagnostics**, save, and verify the first worker before adding the rest. Enter the Duino-Coin account, select **Mine in pool**, and click **Save and restart**. Check **Console** for the first accepted share.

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

The controller streams precompressed web files from flash. Your browser decompresses them. The firmware includes everything needed for the interface, even when connected directly to the setup access point. English uses the built-in page text. Spanish loads one optional dictionary from flash. Switching language leaves mining sessions, the current form and the saved device configuration untouched. See the [ESP8266 serial commands](Master_firmware/ESP8266_Master_firmware/README.md#serial-commands) or [ESP32 serial commands](Master_firmware/ESP32_Master_firmware/README.md#serial-commands) for slot assignment and bus diagnostics.

## Expanding the rig

Choose **Settings → Mining Settings → Workers → Worker count** and select the highest slot in use. For a board with W01, W02 and W04, select 4 and disable W03. Click **Save and restart**. Each enabled slot needs its own I²C address. W01–W32 use `0x10`–`0x2F`, W33–W36 use `0x31`–`0x34` and `0x30` remains reserved for assignment.

The firmware supports 36 slots. The reference hardware has 12. Expand in stages and check free heap, I²C recoveries and pool responses after each change. The number of simultaneous pool sessions depends on [ESP8266 free heap](Master_firmware/ESP8266_Master_firmware/README.md#worker-slots) or the [ESP32 socket budget](Master_firmware/ESP32_Master_firmware/README.md#worker-slots).

An optional SSD1306 display shares the bus. See the [ESP8266](Master_firmware/ESP8266_Master_firmware/README.md#oled-display) or [ESP32](Master_firmware/ESP32_Master_firmware/README.md#oled-display) display settings. It shows Wi-Fi signal, worker and AP client counts, both network names and IPv4 addresses, and total H/s every 1–5 seconds (default 5). The terminal-style console uses a black background and color-coded entries.

Under **Settings → Network Settings**, configure both Wi-Fi interfaces. The setup AP defaults to **I2C Hydra Miner**, gateway 192.168.4.1 and channel 6. You can edit all three values and set an AP password. **Always Active** keeps the setup AP available while the controller is connected to the router. Otherwise the AP provides automatic recovery after 30 seconds offline.

Open **Information** in the Settings sidebar for board, network, OLED and detected I²C device details. **Reboot & Restore** at the bottom restarts the controller or restores its factory settings.

Use **General Settings** to enable the Wi-Fi status LED, set the hostname (default `i2c-hydra-miner`), and choose the shared I²C pins for the workers and OLED. The **Rig Name** under **Mining Settings → Workers** prefixes the worker aliases in the pool dashboard. **Mining Settings** holds the account, mining mode and workers. The OLED is under **Other Settings**. Each section saves independently.

## Hardware

Use one master. The table lists factory pin assignments. If you changed the bus pins under **General Settings**, use the saved pair instead.

| Device | SDA | SCL | Hardware notes |
| --- | --- | --- | --- |
| ESP8266 master | GPIO4 (D2) | GPIO5 (D1) | 4 MB flash. D labels apply to the D1 and NodeMCU boards. |
| ESP32 DevKit V1, WROOM-32, NodeMCU-32S | GPIO21 | GPIO22 | Classic ESP32 |
| ESP32-S2 Saola-1, ESP32-S3 DevKitC-1 | GPIO8 | GPIO9 | Select the flash size of the installed module. |
| ESP32-C3 DevKitM-1 | GPIO4 | GPIO5 | ESP32-C3 profile |
| [ATmega8 family](Worker_firmware/ATmega8_Worker_firmware/README.md), [ATmega168 family](Worker_firmware/ATmega168_Worker_firmware/README.md), [ATmega328 family](Worker_firmware/ATmega328P_Worker_firmware/README.md) | PC4 (A4) | PC5 (A5) | Status LED on PB5 by default. Use TWI0 on ATmega328PB. |
| [LGT8F328P](Worker_firmware/LGT8F328P_Worker_firmware/README.md) | PC4 (A4) | PC5 (A5) | Internal 32 MHz oscillator with divider 1 or 2. |
| [ATtiny25 / 45 / 85](Worker_firmware/ATtiny25-45-85_Worker_firmware/README.md) | PB0 (DIP pin 5) | PB2 (DIP pin 7) | USI bus, PB1 status LED. Disconnect the ISP programmer before testing the bus. |

Connect all grounds. Use pull-ups to **3.3 V** on the master side and a bidirectional I²C level shifter when the worker side pulls the bus to 5 V. Both masters default to 100 kHz.

Use a USB data cable for a development board or a 3.3 V USB–UART adapter for a bare master module. Match the worker clock, fuses, and programming method to the [worker guide](Worker_firmware/README.md) for the installed chip.

## Troubleshooting

| Symptom | What to check |
| --- | --- |
| `ArduinoJson.h` missing or `JsonDocument` fails to compile | For ESP8266, install ArduinoJson 7.4.3. For ESP32, extract the complete sketch including `src/third_party/ArduinoJson/` and open the new copy. |
| `0/12` detected or `UNASSIGNED` | Run `scan`. Confirm the slot range, unique addresses, shared ground and the SDA/SCL mapping. |
| `SCL low` or `SDA low` | Inspect the named line, pull-ups and supply levels. The controller retries bus recovery automatically. |
| Missing dashboard after saving | Rejoin the router network and read the IP at 115200 baud. |
| ESP8266 · `Settings storage unavailable` | Check the 4 MB flash layout with 1 MB for LittleFS. Keep that layout when updating. |
| ESP32 · Settings do not persist | Check that the selected partition table includes NVS and that the upload preserves flash contents. See [ESP32 troubleshooting](Master_firmware/ESP32_Master_firmware/README.md#troubleshooting). |
| Pool selection stalls | Check DNS, NTP and access to [getPool](https://server.duinocoin.com/getPool). For manual selection enter the returned host and TCP port under **Pool node**. Clear the host to return to automatic selection. |
| Hashrate looks wrong or LED timing is off | Check the oscillator and AVR fuses against the build clock. Run the local test on one worker. |
| A share is rejected | Read **Console** for the worker, profile, difficulty and node message. Capture the first rejection before the 64-event device history rolls over. |

## Source and attribution

See [Third-party notices](docs/THIRD-PARTY-NOTICES.md) for bundled code, external build dependencies and upstream license terms.

The [ESP8266](Master_firmware/ESP8266_Master_firmware/Bus.h), [ESP32](Master_firmware/ESP32_Master_firmware/Bus.h), [ATmega8](Worker_firmware/ATmega8_Worker_firmware/Bus.h), [ATmega168](Worker_firmware/ATmega168_Worker_firmware/Bus.h), [ATmega328P](Worker_firmware/ATmega328P_Worker_firmware/Bus.h), [LGT8F328P](Worker_firmware/LGT8F328P_Worker_firmware/Bus.h), and [ATtiny](Worker_firmware/ATtiny25-45-85_Worker_firmware/Bus.h) sketches each include a protocol header so they can build independently. Keep them in sync if you change the packet format. On detection, the master requests the [13-byte identification reply](Worker_firmware/ATmega8_Worker_firmware/README.md#get_device_info-i²c-v1-extension) and caches the MCU model and worker firmware version for the dashboard. A worker with an unrecognized signature or without identification support appears as **Unknown AVR**. All worker firmwares use the same job and status frames. A job travels in three CRC-8 protected frames of 28, 24 and 24 bytes. Each status reply is 19 bytes and includes the job ID.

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

You can also support the project by sending cryptocurrency to one of the Binance deposit addresses below. Choose the table that matches the network you plan to use.

#### Bitcoin, Litecoin, Ethereum and Dogecoin

| Cryptocurrency | Network | Wallet Address |
| --- | --- | --- |
| Bitcoin (BTC) | Bitcoin | `1D3Sc6UfAWggo9K2o16Fms7vxikJWdgdPD` |
| Litecoin (LTC) | Litecoin | `LMwwcq3URqZF9tTAnY9aLGNm44TGr66hz4` |
| Ethereum (ETH) | Ethereum (ERC20) | `0xd85787541e9b916d437892f114c1ee76ecbdb82d` |
| Dogecoin (DOGE) | Dogecoin | `DFfd96nsjchZV9dGV7ZuJTt5csL3GoFVSf` |

#### Binance

Use the following address for transfers on **BNB Smart Chain (BEP20)**.

| Cryptocurrency | Network | Wallet Address |
| --- | --- | --- |
| Bitcoin (BTC) | BNB Smart Chain (BEP20) | `0xd85787541e9b916d437892f114c1ee76ecbdb82d` |
| Litecoin (LTC) | BNB Smart Chain (BEP20) | `0xd85787541e9b916d437892f114c1ee76ecbdb82d` |
| Ethereum (ETH) | BNB Smart Chain (BEP20) | `0xd85787541e9b916d437892f114c1ee76ecbdb82d` |
| Dogecoin (DOGE) | BNB Smart Chain (BEP20) | `0xd85787541e9b916d437892f114c1ee76ecbdb82d` |
| BNB (BNB) | BNB Smart Chain (BEP20) | `0xd85787541e9b916d437892f114c1ee76ecbdb82d` |

**Important:** Always verify the wallet address and select the correct blockchain network before sending a donation.

#### Duino-Coin

> **Send DUCO to `zelecktor`**
>
> Open the [Duino-Coin Web Wallet](https://wallet.duinocoin.com/) and enter `zelecktor` as the recipient. Duino-Coin uses the recipient’s username as the wallet address.

### ⭐ Other Ways to Support

If you are unable to donate, you can still support the project by:

- Starring this repository on GitHub.
- Reporting bugs and suggesting improvements.
- Contributing code or documentation.
- Sharing the project with the Duino-Coin community.
- Building your own Hydra Miner and sharing your results.

Thank you for supporting open-source development.

**One Master. Many Heads.** _Feed the Hydra!_ 🐉
