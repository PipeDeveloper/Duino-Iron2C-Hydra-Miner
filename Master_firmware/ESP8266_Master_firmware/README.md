# Duino Iron2C Hydra Miner · ESP8266 master

**ESP8266 · 4 MB flash · Firmware 1.1.3 · I²C protocol v1**

This folder builds the Wi-Fi controller, pool client, dashboard and browser updater. It contains all project source files needed for every supported ESP8266 profile. You can copy this folder alone, keeping [ESP8266_Master_firmware.ino](ESP8266_Master_firmware.ino) beside its headers and C++ files, including the src/boards directory.

[Arduino IDE](#arduino-ide) · [Arduino CLI](#arduino-cli) · [PlatformIO](#platformio) · [First boot](#first-boot) · [Browser update](#browser-update) · [Project overview](../../README.md)

## LGT8F328P identification

The [LGT8F328P worker](../../Worker_firmware/LGT8F328P_Worker_firmware/README.md#get_device_info-i²c-v1-extension) and the ATmega328P share signature `1E 95 0F`. The master recognizes LGT8F328P at both clocks when the identification and LGT bits are set (`capabilities & 0x03` equals `0x03`). For older builds without the LGT bit, the same signature selects LGT8F328P at 32 MHz and ATmega328P at 16 MHz. To enable 16 MHz detection, update both devices from this package and restart the master to refresh the cached identity.

For [ATmega328 family worker 1.3.1](../../Worker_firmware/ATmega328P_Worker_firmware/README.md#performance) at 8 or 16 MHz and identified [LGT8F328P worker 1.1.0](../../Worker_firmware/LGT8F328P_Worker_firmware/README.md#performance) at 16 or 32 MHz, the dashboard, serial log and pool submission use the same inferred attempt count. Other profiles retain the previous calculation. The answer and elapsed time pass through unchanged. This requires no additional I²C reads.

## Supported boards

| Physical hardware (4 MB) | Arduino IDE selection (Core 3.1.2) | PlatformIO environment | PlatformIO board ID |
| --- | --- | --- | --- |
| LOLIN (WEMOS) D1 mini, reference | LOLIN(WEMOS) D1 R2 & mini | `wemos_d1_mini` (default) | `d1_mini` |
| LOLIN (WEMOS) D1 R2 | LOLIN(WEMOS) D1 R2 & mini | `wemos_d1_r2` | `d1_mini` |
| NodeMCU 1.0 (ESP-12E Module) | NodeMCU 1.0 (ESP-12E Module) | `nodemcu_v1` | `nodemcuv2` |
| NodeMCU V2 (1.0 layout) | NodeMCU 1.0 (ESP-12E Module) | `nodemcu_v2` | `nodemcuv2` |
| ESP-12E | Generic ESP8266 Module | `esp12e` | `esp12e` |
| ESP-12F | Generic ESP8266 Module | `esp12f` | `esp12e` |
| Generic ESP8266 module with 4 MB | Generic ESP8266 Module | `generic_esp8266_4mb` | `esp12e` with the Generic variant |

The board menu or build environment selects the profile at compile time. D1 R2 and mini share one definition. Both NodeMCU environments target the 1.0 design. PlatformIO's `d1` and `nodemcu` IDs refer to the older D1 R1 and NodeMCU 0.9. ESP-12F and Generic use the registered ESP-12E 4 MB manifest. The Generic environment selects the core's Generic variant and board macro. Arduino IDE uses the Generic profile for bare modules. The serial banner and **Settings → Information → Board profile** report the selected build family.

[Arduino Core 3.1.2 board definitions](https://github.com/esp8266/Arduino/blob/3.1.2/boards.txt) · [PlatformIO 4.2.1 board manifests](https://github.com/platformio/platform-espressif8266/tree/v4.2.1/boards)

## Before compiling

- Use a supported 4 MB ESP8266. The Wemos D1 mini is the reference board. With factory settings, connect **D2 / GPIO4** to SDA, **D1 / GPIO5** to SCL and share ground with the workers. Keep bus levels compatible with the 3.3 V GPIOs. The default bus speed is 100 kHz.
- [Config.h](Config.h) sets the initial `DEFAULT_WORKER_COUNT` to 12. Use the web interface to change the count from 1 to 36 after flashing.
- Leave the Wi-Fi and account defaults empty. Enter your private settings in the browser after flashing. When upgrading a 12-worker board from 0.3.4, 0.3.5 or 0.3.6, keep the same 4 MB / 1 MB filesystem layout and the existing ATmega8 firmware.

> **Network access.** The setup access point is open by default. Anyone who can reach the HTTP dashboard can change the configuration or install firmware. Use a trusted, isolated network and keep the dashboard off the public Internet. Settings are stored in the controller flash. The pool selector uses HTTPS and mining sessions use plain TCP.

## Arduino IDE

In Arduino IDE 2, open **Preferences → Additional Boards Manager URLs** and add this URL.

~~~text
https://arduino.esp8266.com/stable/package_esp8266com_index.json
~~~

In **Boards Manager**, install **esp8266 by ESP8266 Community 3.1.2**. In **Library Manager**, install **ArduinoJson by Benoit Blanchon 7.4.3**. The web assets are part of the sketch, so there is no filesystem image to upload.

1. Open [ESP8266_Master_firmware.ino](ESP8266_Master_firmware.ino).
2. Under **Tools → Board → esp8266**, select the board using the [supported boards table](#supported-boards). The selected core target determines the hardware profile.
3. Choose **Flash Size → 4MB (FS:1MB OTA:~1019KB)**. Set CPU to 80 MHz. For Generic select flash mode DIO and flash frequency 40 MHz. The supported development-board definitions already select those flash parameters. Select **Only Sketch** for flash erasure when preserving an existing installation.
4. Select the USB port, click **Verify**, then **Upload**. For a subsequent browser update, use **Sketch → Export Compiled Binary** and select `ESP8266_Master_firmware.ino.bin`.
5. Open **Serial Monitor** at **115200 baud** with **Newline** selected. Continue to [First boot](#first-boot).

For boards with USB, select their USB serial port. A bare ESP-12E/F needs a regulated 3.3 V supply and a 3.3 V USB–UART adapter with common ground and crossed TX/RX. Use the carrier's programming controls to hold GPIO0 low during reset, start the upload, then release GPIO0 and reset for normal boot.

## Arduino CLI

Install [Arduino CLI](https://arduino.github.io/arduino-cli/latest/installation/) and run the commands from the directory containing this README. The examples use Arduino CLI 1.6.0. Run `arduino-cli config init` once if you need to create a CLI configuration file.

~~~sh
arduino-cli config add board_manager.additional_urls https://arduino.esp8266.com/stable/package_esp8266com_index.json
arduino-cli core update-index
arduino-cli core install esp8266:esp8266@3.1.2
arduino-cli lib install "ArduinoJson@7.4.3"
arduino-cli board list
~~~

Replace `COM5` with the port from `arduino-cli board list`, such as `/dev/ttyUSB0` on Linux or `/dev/cu.usbserial-…` on macOS. Close any serial monitor using the port before uploading.

~~~sh
arduino-cli compile --fqbn esp8266:esp8266:d1_mini:eesz=4M1M --clean --build-path .build/wemos --output-dir build/wemos .
arduino-cli upload --fqbn esp8266:esp8266:d1_mini:eesz=4M1M --port COM5 --input-dir build/wemos .
arduino-cli monitor --port COM5 --config baudrate=115200
~~~

The example targets the D1 family. For NodeMCU use `esp8266:esp8266:nodemcuv2:eesz=4M1M`. For a bare module use `esp8266:esp8266:generic:eesz=4M1M,FlashMode=dio,FlashFreq=40,xtal=80,led=2`. Use the same FQBN for compile and upload.

The browser updater also accepts `build/wemos/ESP8266_Master_firmware.ino.bin`.

## PlatformIO

Open this sketch directory or the repository root in PlatformIO IDE. In **Project Tasks**, expand an environment from the board table and select **General → Build** or **Upload**. Both project entry points default to `wemos_d1_mini`. Replace the environment and serial port in these examples as needed.

~~~sh
pio run -e wemos_d1_mini
pio run -e wemos_d1_mini -t upload --upload-port COM5
pio device monitor --port COM5 --baud 115200
~~~

For another board, use the same environment for both commands. For example, `pio run -e esp12f` compiles the ESP-12F master, and `pio run -e esp12f -t upload` programs it via the configured serial port. The worker targets are listed in the [AVR build guide](../../Worker_firmware/README.md).

The image for the browser updater is `.pio/build/<environment>/firmware.bin`. The master's [platformio.ini](platformio.ini) inherits one common configuration from [boards.ini](boards.ini). Both entry points use the same seven environments, ArduinoJson 7.4.3, Espressif 8266 platform 4.2.1, 80 MHz CPU, 40 MHz DIO flash, LittleFS and `eagle.flash.4m1m.ld`. Select **Upload** for an application update. Uploading a filesystem image overwrites the saved settings.

## First boot

1. On an unconfigured ESP8266, join **I2C Hydra Miner**. Stay connected if your phone reports no Internet. Open [Settings](http://192.168.4.1/settings).
2. Open **Network Settings** and choose the router under **Wi-Fi Network**. Enter its password and select **Save and apply network**. Reconnect through the router and open the IP shown in the serial monitor.
3. Under **General Settings**, set the network hostname used by DHCP and mDNS. The default hostname is `i2c-hydra-miner`. Enter a single label of 1–32 letters, digits or hyphens, starting and ending with a letter or digit. Save and reopen the dashboard at the saved hostname followed by `.local`, or use the station IP.
4. Open **Mining Settings**. Enter the Duino-Coin account, optional mining key, operating mode and worker aliases. Choose **Save and restart**.
5. Open **Other Settings** to configure the OLED. Each save applies the selected section and restarts the controller. Save a section before editing another if you want to keep both changes.

For a new installation the security selector defaults to WPA2-PSK. Choose **WPA/WPA2-PSK** for an older router. Previously configured devices migrate with WPA compatibility. For an open access point select the open-network checkbox. The supplied ESP8266 core uses 2.4 GHz WPA/WPA2 personal networks.

Under **Advanced options**, choose DHCP or manual IPv4. In manual mode enter a host address, contiguous subnet mask and a distinct gateway in the same subnet. Optional DNS servers support pool discovery and time synchronization. An empty primary DNS uses the gateway. **Save and apply network** saves the network fields and restarts the controller. Open its new address after reconnecting. Use **Save and restart** to apply the current section.

Under **Wi-Fi Access Point**, set the AP SSID (up to 32 bytes), gateway address on a /24 subnet and channel (1–11). The factory AP is **I2C Hydra Miner**, open, on channel 6 at 192.168.4.1. To protect it, clear **Open access point (no password)** and enter an 8–63 byte password. Selecting the checkbox removes the stored AP key. When the router is connected, both interfaces use the router’s channel. After changing the AP address or SSID, reconnect using the new values.

Valid LittleFS settings take priority over the defaults at startup. Empty password fields retain saved keys. Use the checkboxes to remove them. Under **Network Configuration → Wi-Fi Access Point**, enable **Always Active** and choose **Save and apply network** to keep the setup AP available alongside the router. The default is off. With an empty router SSID the AP starts immediately. With a configured SSID it opens after 30 seconds offline and closes once the router connection returns. The station attempts to connect at boot or on loss of an established connection and retries at 60-second intervals. An ongoing Wi-Fi scan postpones the next retry. Clearing the router SSID and applying the network settings removes the saved station credentials.

## Information and maintenance

Open **Settings → Information** to view board and memory details, Wi-Fi station and access point status, the OLED and the I²C devices detected by the controller. **Refresh** reads a new status snapshot and leaves any edits in other sections intact. Inventory covers enabled workers and the configured OLED. Worker names, models, firmware and configured clock frequencies come from the existing bus cache.

Under **Reboot & Restore**, choose **Reboot** to restart with the saved settings. **Restore** asks for confirmation, saves the same defaults used on first boot and restarts. This resets the controller network, hostname, pool account, rig, worker slots, aliases and display configuration. Each AVR retains its EEPROM address. For the distributed defaults, join the open **I2C Hydra Miner** network and visit 192.168.4.1. Custom builds restore their compiled defaults.

## I2C bus pins

In **General Settings → I²C bus pins**, choose the data pin (SDA) and clock pin (SCL) wired to the bus. Each selector shows native GPIO numbers. The D1 and NodeMCU profiles also display the board pin labels. Available pins are D1 / GPIO5, D2 / GPIO4, D5 / GPIO14, D6 / GPIO12 and D7 / GPIO13. Select a different pin for each signal and click **Save and restart**. The workers and optional OLED use the same pair. **Settings → Information → I²C devices** and the startup serial message show the active assignment.

New installations and factory restore use GPIO4 for SDA and GPIO5 for SCL. An upgrade from 0.5.7 reads the saved GPIO pair and all other settings from the existing LittleFS file, including non-default pins. Files that predate pin selection receive GPIO4/5. Saving settings writes the new format.

## Built-in LED

Under **General Settings**, select **Enable built-in LED** and save to use the master LED as a Wi-Fi station indicator. It lights while connected to the router and turns off after disconnection. It is disabled on a new installation or upgrade. Choose this option on a bare module only if an LED is fitted.

D1 boards use active-low GPIO2. NodeMCU uses the core's built-in LED (GPIO2 by default, GPIO16 when selected in the Arduino board menu). For a bare ESP-12E/F or Generic module, GPIO2 is the default assumption when enabled. In Arduino IDE select the actual **Builtin Led** pin if that menu is available. For a custom carrier, set the pin and polarity in the [module profile](src/boards/Module.h), or set the pin to `-1` for a carrier without an LED. Serial, flash and active I²C pins are reserved. When disabled, the firmware leaves the LED GPIO alone.

## Worker identification

Install worker 0.4.0 to display its MCU and firmware in the dashboard. The controller makes one identification attempt after a valid mining status confirms presence. An observed I²C disconnect or worker reset permits a fresh attempt. Pool reconnects, job completion and dashboard refreshes reuse the cached result. A missing response, legacy status prefix, wrong byte count, unsupported protocol or bad CRC leaves identification unavailable and mining continues. A valid response with an unlisted signature still supplies the firmware version.

Each enabled slot caches the signature, configured clock, firmware triple, protocol, capabilities and catalog index. The existing worker row in the status API appends model and firmware at indexes 14 and 15. An unavailable value is JSON null. The dashboard displays **Unknown AVR** for a connected worker with an unknown model and a dash for missing firmware.

[AvrCatalog.h](AvrCatalog.h) groups devices with identical signatures. Entries were checked against the device headers in the Atmel AVR-GCC 7.3.0 toolchain distributed with Arduino. The PB series has distinct signatures; see Microchip’s [48/88/168 migration table](https://onlinedocs.microchip.com/oxy/GUID-EDDC5F14-E7DB-4996-8AE5-E37AE12FEF7F-en-US-2/GUID-9962F7AD-84C2-4AB8-ACA4-8AAF009AD788.html) and [328 series signature table](https://onlinedocs.microchip.com/oxy/GUID-CBDC1838-0100-4F26-A45A-134958193C3B-en-US-4/GUID-5A8FB4BC-BC6B-47F2-AACE-6B6B107D5E8A.html).

## Worker slots

1. Under **Settings → Mining Settings → Workers**, enter the **Rig Name** (default `I2C-Hydra`) used as the prefix in each pool worker ID and set **Worker count** to the highest physical slot number. For W01–W12 leave 12 selected. For W01–W36 select 36.
2. Turn off unused slots. Each switch preserves its slot address and saved alias. Disabling W05 leaves W06 at `0x15`. Reducing the count hides higher slots and preserves their saved switches and aliases. You can disable all slots for maintenance.
3. Check the active count and the preview of each pool name. Enabled aliases must be unique. Select **Save and restart**.
4. In **Local diagnostics**, check every expected slot. In **Mine in pool**, follow the color-coded terminal and the free heap in the 30-second summaries. The worker filter follows the physical slot number even with gaps.

The scheduler polls enabled slots only. The serial `scan` command still checks all 36 addresses and `0x30` for diagnostics. Setting the count cannot reprogram an AVR. See [worker addresses](../../Worker_firmware/ATmega8_Worker_firmware/README.md#worker-addresses) before adding chips, especially W33–W36. Worker 0.2.5 remains usable on W01–W12. Higher slots require worker 0.3.0 or later.

The controller allocates worker state only for enabled slots. Each mining worker uses one TCP session. On the ESP8266, available heap, network load and the pool can limit simultaneous sessions. The master defers new connections below 9,000 bytes of free heap. The worker result polling interval is 40 ms through 12 active slots and 6 ms per active slot above 12. Expand in small groups and check for resource errors, missed workers, bus recoveries and restarts. The 36-slot setting has been tested in software only.

## OLED display

Use a 0.96-inch **SSD1306, 128 × 64, I²C** module. Connect the display to the same SDA and SCL as the workers (D2 and D1 by default) and share ground. Use a module rated for 3.3 V, power it from 3V3 and check that its pull-ups keep SDA and SCL at 3.3 V. Check pin labels before connecting. Other controllers and 128 × 32 panels require a different driver.

Under **Settings → Other Settings → OLED display**, check **Enable OLED**, choose the module's 7-bit address (`0x3C` or `0x3D`) and select **Save and restart**. The default is off. No extra library or filesystem upload is needed.

| Readout | Meaning |
| --- | --- |
| Wi-Fi or N/C | One to four filled bars when connected to the router. N/C when disconnected, including AP-only mode. |
| Pickaxe | Detected workers / enabled slots |
| AP antenna | Number of connected clients. An active AP with no clients shows 0. An inactive AP shows a dash. |
| STA | Router SSID and station IPv4 address. The configured name remains visible while reconnecting. |
| AP | Configured access point SSID and active IPv4 address. Inactive interfaces show a dash for their IP. |
| TOTAL H/S | Sum of the latest valid per-worker rates |

The 128 × 64 layout reserves two lines per network. STA:, IP:, AP: and IP: use a fixed value column. Names over 21 display characters alternate between the beginning and end on successive OLED refreshes. TOTAL H/S: and its value share one line at normal size. Printable ASCII keeps its case, common accented Latin letters use their base letter, and unsupported characters appear as a question mark.

Set **Refresh interval** to 1, 2, 3, 4 or 5 seconds. The default is 5 seconds. It excludes missing workers, write errors and samples older than 60 seconds. With no usable results it displays `--`. The driver builds one 128-byte page at a time and interleaves 32-byte display transfers with AVR work. If the display does not acknowledge, check the selected address and module type. The driver retries at the next snapshot.

## Language and compatibility

Choose **English** or **Español** on Dashboard, Console, Settings or Firmware Update. A new browser starts in English regardless of its system language. The selection applies immediately, including to existing console rows. The browser stores `duco.language` per origin. IP addresses, the setup AP and `i2c-hydra-miner.local` have separate preferences.

The [shared script](web/ui.js) and [Spanish dictionary](web/es.json) are embedded in ESP8266 program flash. The browser requests `/es.json` only when Spanish is selected. Both assets use a firmware version in their URL for caching. There is no translation service, filesystem upload, device reboot or flash settings write for a language change. If the dictionary fails to load, the English UI stays usable. Select Spanish again to retry.

The old paths `/configuracion` and `/consola` remain available alongside `/settings` and `/console`. The dashboard request `/api/estado` returns active slots. Each worker row retains the first 12 fields and adds the physical slot number at index 12 and the saved enable flag at index 13. Use `/api/estado?settings=1` for all 36 slots. The top-level fields `slots`, `enabled`, `oled` and `oledReady` report the slot limit, active count, display address (zero when disabled) and display status.

Settings from 0.4.0 retain the worker switches and aliases, and migrate to DHCP and a five-second OLED interval. Earlier 12-slot settings are also supported. The old file stays intact until you save. Earlier firmware cannot read the new settings format. Keep a private copy of your settings for a downgrade.

Human-readable status text in the API and the serial monitor is now English. Update automation that compares those strings. Worker names, SSIDs and messages supplied by the pool retain their original text.

## Editing the web interface

For normal builds, open the sketch directly. The generated [HydraWeb.h](HydraWeb.h) ships with the source. Neither Python nor a separate filesystem upload is required to build the firmware.

To change the interface, edit [the shared header](web/header.html), [the palette and layout](web/hydra.css) or one of the pages in [web](web/). The browser receives the [ESP8266 logo](web/hydra.svg) through a versioned URL. The dashboard polls after each response with a one-second delay. The console normally waits 1.5 seconds and uses its existing shorter interval when catching up with buffered events.

After a web edit or a version change in [Master.h](Master.h), run these commands from this sketch directory with Python 3.9 or newer.

~~~sh
python3 pack_web.py
python3 pack_web.py --check
~~~

The [packer](pack_web.py) inserts the shared header, sets the active page, adds the firmware version to asset URLs and gzip-compresses each file independently. Commit the regenerated header alongside the edited source. Increment the firmware version before distributing changed assets so browsers request fresh copies. The browser handles decompression. The Wemos sends the binary payloads directly from program flash. The browser update uses the same application image format.

## Serial commands

Connect to the **ESP8266** at 115200 baud with a newline terminator. Wait for `I2C: workers enabled.` before scanning or assigning addresses. Follow the [worker instructions](../../Worker_firmware/ATmega8_Worker_firmware/README.md#worker-addresses) before using `assign`.

| Command | Action |
| --- | --- |
| `scan` | Check all 36 slot addresses and the setup address for valid response frames. |
| `assign N` | Assign a single unconfigured worker to free slot `N`, from 1 to 36. |
| `start` | Resume I²C after a watchdog pause or request immediate bus recovery. |

Earlier installations can still use `asignar N` and `iniciar` as aliases for `assign N` and `start`.

## Verify operation

- **Local test.** In **Local diagnostics**, the first known answer is nonce 50, followed by repeated jobs with nonce 1000. Look for `OK nonce=1000` on the controller serial monitor. The share counters stay at zero. Switch back to **Mine in pool** and save when finished.
- **Pool mining.** Check **Dashboard** for a node and active workers. Open **Console** for the pool verdict. `GOOD` and `BLOCK` increment accepted shares. `BAD` increments rejected shares and shows the requested profile and a reason when the node provides one.
- **LEDs.** Each AVR flashes twice at boot and once when the controller reads a complete solution. Pool confirmation arrives later. To drive an active-low LED, set `LED_ACTIVE_LOW` to `1` in the worker configuration.
- **Timing.** `Compute` measures AVR compute time. `AVR idle` measures the idle interval before the next job. `RTT` measures the wait for pool feedback. The dashboard computes H/s from candidates tested, including nonce zero, divided by AVR compute time.

The reference board uses `INITIAL_ATMEGA8_HPS = 710.0f` to request the initial `ARM` difficulty profile. This is a pool profile label. After a calculation lasting at least 100 ms, the controller uses the measured rate for that slot. If your hardware runs at a different speed, use the local test to choose an appropriate starting estimate.

The lower-right button switches between a 450 px and a 680 px terminal, bounded by the viewport height. The black console uses a monospaced font and color-coded event types. It retains 64 events on the controller and up to 250 in the open page. Pause or filter by worker when investigating an incident. The ratio shown in a console event covers all workers since restart. Per-worker counters appear on the dashboard.

## Browser update

1. Build for the physical board using the same flash layout as the running controller. Choose the application binary from the table below.
2. Visit **Settings → Firmware Update** at `/firmware` and click **Choose file**. Select the ESP8266 application. AVR `.hex` files and filesystem images are incompatible.
3. Select **Install and restart**. Keep the board powered while it checks the length, CRC32 and firmware image.
4. Reopen the dashboard and check the header for **1.1.3**, the expected number of workers and the next pool response. The worker firmware stays on the ATmega8 chips.

| Build method | Image to select |
| --- | --- |
| Arduino IDE, Export Compiled Binary | `ESP8266_Master_firmware.ino.bin` in the exported build folder |
| Arduino CLI | `build/wemos/ESP8266_Master_firmware.ino.bin` |
| PlatformIO | `.pio/build/<environment>/firmware.bin` |

## Troubleshooting

| Symptom | What to check |
| --- | --- |
| `ArduinoJson.h` missing or `JsonDocument` fails to compile | Install ArduinoJson 7.4.3 for the controller. Check that the IDE opened the correct sketch folder. |
| `0/12` detected or `UNASSIGNED` | Run `scan`. Confirm the slot range, unique addresses, shared ground and the SDA/SCL mapping. |
| `SCL low` or `SDA low` | Inspect the named line, pull-ups and supply levels. The controller retries bus recovery automatically. |
| Missing dashboard after saving | Rejoin the router network and read the IP at 115200 baud. |
| `Settings storage unavailable` | Verify the 4 MB / 1 MB filesystem layout. Use the same partition layout when updating. |
| Pool selection stalls | Check DNS, NTP and access to [getPool](https://server.duinocoin.com/getPool). For manual selection enter the returned host and TCP port under **Pool node**. Clear the host to return to automatic selection. |
| Hashrate looks wrong or LED timing is off | Check the oscillator and AVR fuses against the build clock. Run the local test on one worker. |
| A share is rejected | Read **Console** for the worker, profile, difficulty and node message. Capture the first rejection before the 64-event device history rolls over. |

## Source map

| Files | Responsibility |
| --- | --- |
| [Board profile selector](src/boards/BoardProfile.h) | Core target, pin labels, LED availability and polarity |
| [Oled.cpp](Oled.cpp), [Oled.h](Oled.h) | SSD1306 driver and selectable refresh interval |
| [Master.cpp](Master.cpp), [Jobs.h](Jobs.h) | Schedule the workers and process pool jobs |
| [I2cMaster.cpp](I2cMaster.cpp), [Link.h](Link.h), [Bus.h](Bus.h) | Bus timing, frames and recovery |
| [PoolNode.cpp](PoolNode.cpp), [PoolSocket.h](PoolSocket.h), [PoolCA.h](PoolCA.h) | Discover the mining node and manage TCP sessions |
| [DeviceSettings.cpp](DeviceSettings.cpp), [Network.cpp](Network.cpp) | Store settings and manage Wi-Fi |
| [Panel.cpp](Panel.cpp), [WebSettings.cpp](WebSettings.cpp), [Console.cpp](Console.cpp) | HTTP endpoints, updates and event history |
| [Dashboard](web/index.html), [console](web/console.html), [settings](web/settings.html), [updater](web/firmware.html), [shared UI](web/ui.js) | Web pages, styling and browser localization |
