# Duino Iron2C Hydra Miner · ESP32 master

**ESP32 · 4 MB or 8 MB flash · Firmware 1.0.0 · I²C protocol v1**

The DOIT ESP32 DEVKIT V1 with an ESP-WROOM-32 module is the reference board. The ESP32 requests pool jobs, schedules AVR workers over I²C and submits their results. The workers perform the hashing. Arduino IDE on Windows compiled this firmware with core 3.3.12. A separate Linux build with Arduino CLI and core 4.0.0 succeeded for DOIT ESP32 DEVKIT V1 and NodeMCU-32S. Hardware timing and pool throughput still require bench testing.

[Supported boards](#supported-boards) · [Arduino IDE](#arduino-ide) · [Arduino CLI](#arduino-cli) · [PlatformIO](#platformio) · [First boot](#first-boot) · [Browser update](#browser-update) · [Project overview](../../README.md)

<a id="board-and-pin-selection"></a>

## Supported boards

| Board or module | Arduino IDE board | PlatformIO environment | SDA | SCL |
| --- | --- | --- | ---: | ---: |
| DOIT DevKit V1, WROOM-32 | DOIT ESP32 DEVKIT V1 | `master_esp32_devkit_v1` (default) | GPIO21 | GPIO22 |
| Generic ESP32-WROOM-32 development board | ESP32 Dev Module | `master_esp32_wroom` | GPIO21 | GPIO22 |
| NodeMCU-32S | NodeMCU-32S | `master_esp32_nodemcu_32s` | GPIO21 | GPIO22 |
| ESP32-S2-Saola-1 | ESP32S2 Dev Module | `master_esp32_s2_saola_1` | GPIO8 | GPIO9 |
| ESP32-S3-DevKitC-1, N8 | ESP32S3 Dev Module | `master_esp32_s3_devkitc_1` | GPIO8 | GPIO9 |
| ESP32-C3-DevKitM-1 | ESP32C3 Dev Module | `master_esp32_c3_devkitm_1` | GPIO4 | GPIO5 |

One sketch serves all six profiles. Choose the board matching your hardware and rebuild for each chip family. [BoardProfile.h](src/boards/BoardProfile.h) selects a GPIO list from the compiler target. **Settings → General Settings** lets you reassign SDA and SCL and enable the Wi-Fi indicator when the Arduino variant defines a usable LED. The indicator starts disabled. Both the DOIT V1 and NodeMCU-32S variants define GPIO2 for the LED. Addressable LED wiring can differ between revisions of S2, S3 and C3 boards. Match the selected variant to your actual board if you enable the LED.

<a id="wiring-and-first-test"></a>

## Before compiling

- With power off, connect only one master. For the DevKit V1, connect GPIO21 to SDA and GPIO22 to SCL. Use the [board table](#supported-boards) for the other profiles. Connect the master and worker grounds.
- Use 3.3 V pull-ups on the ESP32 side. If the worker board pulls either line to 5 V, use a bidirectional I²C level shifter.
- Keep the sketch folder intact, including `src/`, the embedded web resources and the bundled ArduinoJson header. The default configuration enables 12 slots and a 100 kHz bus.

> **Network access.** The setup access point is open by default. Anyone who can reach the dashboard can change settings or upload firmware. Use a trusted, isolated network and keep the dashboard off the public Internet.

## Arduino IDE

1. In **Preferences → Additional Boards Manager URLs**, add the [Espressif boards index](https://espressif.github.io/arduino-esp32/package_esp32_index.json).
2. In **Boards Manager**, install the recommended version, **esp32 by Espressif Systems 3.3.12**. Extract the entire project into a fresh folder. The [ArduinoJson 7.4.3 single header](src/third_party/ArduinoJson/ArduinoJson-v7.4.3.h) and its [MIT license](src/third_party/ArduinoJson/LICENSE.txt) ship with the sketch. The ESP32 build needs no Library Manager installation.
3. Open [ESP32_Master_firmware.ino](ESP32_Master_firmware.ino), select the board in the table and the USB port. Keep the selected board's default CPU and flash timing. For **DOIT ESP32 DEVKIT V1** or **NodeMCU-32S**, use the variant's default 4 MB partition layout. For the generic ESP32, S2, S3 and C3 profiles choose **Minimal SPIFFS (1.9MB APP with OTA/128KB SPIFFS)** and the flash size fitted to the board. The S3 N8 profile uses 8 MB. The reference classic, S2 and C3 boards use 4 MB.
4. Click **Verify**, then **Upload**. The console reports actual program size and static RAM. The HTML, translations and OLED font are embedded. Configuration uses NVS.

The DOIT and NodeMCU variants have a 1,310,720-byte application limit in this core. If a WROOM-32 build exceeds that limit, select **ESP32 Dev Module** and **Minimal SPIFFS** for 1,966,080 bytes per OTA slot. Flash via USB when changing partition layouts. The generic variant can expose a different built-in LED mapping.

If Arduino IDE still reports a missing `ArduinoJson.h`, close the previous sketch and open this copy. Check that [Master.h](Master.h) reports 1.0.0 and that [PoolNode.cpp](PoolNode.cpp) includes the header under `src/third_party/ArduinoJson/`. Keep the entire `src/` tree with the sketch. Extracting into a fresh directory also avoids stale copies of `Network.cpp` and `Console.cpp`, renamed to `HydraNetwork.cpp` and `HydraConsole.cpp` to avoid header-name conflicts with the board package.

### Alternative core 4.0.0 on Windows

To build with Arduino-ESP32 **4.0.0**, select that version in Boards Manager and use the same sketch and board settings above. Try **Verify** first. If linking stops at `configure_link_libs.cmd` and Windows reports that the first part of your user path is not recognized as a command, apply this workaround once for the installed 4.0.0 core.

1. Close Arduino IDE and open `%LOCALAPPDATA%\Arduino15\packages\esp32\hardware\esp32\4.0.0` in File Explorer. For a custom installation, use the platform folder printed in the verbose build log.
2. Beside `platform.txt`, create or edit `platform.local.txt`. Keep existing unrelated properties and set the following Windows pre-link recipe on a single line.

   ```ini
   recipe.hooks.linking.prelink.1.pattern.windows=cmd.exe /d /c call "{runtime.platform.path}\tools\configure_link_libs.cmd" "{build.path}" "{compiler.sdk.path}"
   ```

3. Reopen Arduino IDE and click **Verify**. With verbose compilation enabled, the pre-link command starts with `cmd.exe /d /c call`. A successful build ends with the program storage and dynamic memory summaries.

This workaround was verified with **NodeMCU-32S** on Windows. It applies to the local board package and may need to be reapplied after reinstalling 4.0.0. Core **3.3.12** uses the standard instructions above.

## Arduino CLI

From the project root, substitute the serial port for your board. The commands below target the DevKit V1.

~~~sh
arduino-cli core update-index --additional-urls https://espressif.github.io/arduino-esp32/package_esp32_index.json
arduino-cli core install esp32:esp32@3.3.12 --additional-urls https://espressif.github.io/arduino-esp32/package_esp32_index.json
arduino-cli compile --fqbn esp32:esp32:esp32doit-devkit-v1 --output-dir build/esp32devkit Master_firmware/ESP32_Master_firmware
arduino-cli upload -p COM5 --fqbn esp32:esp32:esp32doit-devkit-v1 --input-dir build/esp32devkit Master_firmware/ESP32_Master_firmware
~~~

Use the same FQBN for compilation and upload. The [Arduino CLI workflow](../../.github/workflows/arduino-build.yml) selects core 3.3.12 and the following board options. DOIT DevKit V1 and NodeMCU-32S use their default partition layouts.

| Board | FQBN |
| --- | --- |
| ESP32 DOIT DevKit V1 | `esp32:esp32:esp32doit-devkit-v1` |
| ESP32 WROOM-32 | `esp32:esp32:esp32:PartitionScheme=min_spiffs,FlashSize=4M` |
| ESP32 NodeMCU-32S | `esp32:esp32:nodemcu-32s` |
| ESP32-S2 Saola-1 | `esp32:esp32:esp32s2:PartitionScheme=min_spiffs,FlashSize=4M` |
| ESP32-S3 DevKitC-1 N8 | `esp32:esp32:esp32s3:PartitionScheme=min_spiffs,FlashSize=8M` |
| ESP32-C3 DevKitM-1 | `esp32:esp32:esp32c3:PartitionScheme=min_spiffs,FlashSize=4M` |

## PlatformIO

This folder defaults to `master_esp32_devkit_v1` (DOIT DevKit V1). The repository root defaults to `master_esp8266_wemos_d1_mini`. From the root, always select an ESP32 environment from the board table. Both project entry points share the ESP32 [board definitions](boards.ini), pinned to Espressif32 6.12.0 (Arduino-ESP32 2.0.17). PlatformIO installs its own core separately from Arduino IDE and uses the same bundled ArduinoJson header. Select **Project Tasks → environment → Build / Upload**, or run:

~~~sh
pio run -e master_esp32_devkit_v1
pio run -e master_esp32_devkit_v1 -t upload --upload-port COM5
pio device monitor -b 115200 -p COM5
~~~

## First boot

1. Upload over USB and open Serial Monitor at **115200 baud** with a newline terminator. On an unconfigured board, join **I2C Hydra Miner** and open [Settings](http://192.168.4.1/settings).
2. Open **Network Settings → Wi-Fi Network**, select your router, and click **Save and apply network**. Reconnect to the router and open the station IP shown on the serial monitor.
3. For unassigned chips, follow the [worker guide](../../Worker_firmware/README.md) and use the [serial commands](#serial-commands). Existing worker addresses survive a master replacement.
4. Under **Mining Settings → Workers**, select the highest slot in use and disable any gaps. Choose **Local diagnostics** and save. [Check the results](#verify-operation) before switching to **Mine in pool**.

<a id="runtime-and-updates"></a>

## Settings and hardware

### Information and maintenance

Open **Settings → Information** to review the board, Wi-Fi, OLED, and detected workers. Network, mining, GPIO, and OLED settings reside in ESP32 NVS. The Wi-Fi and Duino-Coin credentials start blank. **Reboot & Restore** resets controller settings independently of worker addresses.

**Network.** Without a saved SSID the setup AP starts immediately. A configured station that stays offline for 30 seconds also opens the AP. The master retries the station roughly once per minute. **Always Active** keeps the AP accessible after the router connects. Wi-Fi scan, manual IPv4 and DHCP are available in the bilingual web panel.

### I2C bus pins

Select distinct SDA and SCL pins in **General Settings**. Use the [factory pin pair](#supported-boards) for your board after a reset. The OLED and workers share this bus.

### Built-in LED

Enable the Wi-Fi indicator under **General Settings** if the board provides a usable LED. Check the LED wiring on your module and avoid assigning the same GPIO to the I²C bus.

### Worker identification

The master reads `GET_DEVICE_INFO` during detection and caches the reply. Refreshing the dashboard uses the cached data. After replacing a worker, check its model and firmware in **Dashboard** and the configured clock in **Information**.

### Worker slots

**Mining.** Local and pool modes use the existing AVR wire protocol v1, including CRC checks and cached device identification. The ESP32 supports 36 configured slots. It budgets pool TCP sessions from the SDK's socket and TCP limits, reserving four for other services. With 16 sockets and 16 active TCP connections, this budget permits up to 12 pool sessions. The actual limit depends on the SDK configuration. When additional workers wait, sessions rotate after pool feedback. Waiting for a session reduces the time spent hashing. Counts and accepted/rejected shares are tracked per slot.

**Pool selection.** Automatic selection uses DNS, NTP and HTTPS with the bundled trust anchors. A manual node uses the specified hostname and TCP port. The console records pool feedback and round-trip time.

### OLED display

Enable the optional 128 × 64 SSD1306 display under **Other Settings**. Select `0x3C` or `0x3D` and a refresh interval of 1–5 seconds. Check the SSIDs, IP addresses, worker count and total H/s.

### Language and compatibility

English is the default. Select **Español** in the navigation bar. The browser stores the language separately for each device address. The embedded interface works without an Internet connection.

## Serial commands

Use **115200 baud** and a newline terminator. Connect only one unassigned worker at a time.

| Command | Action |
| --- | --- |
| `scan` | Check all 36 worker addresses and the unassigned address `0x30`. |
| `assign N` | Assign a free slot from 1 to 36. For example, `assign 1` sets W01 to `0x10`. Run `scan` again to confirm. |
| `start` | Resume I²C after a watchdog pause or request bus recovery. |

## Verify operation

- **Local diagnostics.** Check for the expected worker count on **Dashboard**. With 12 assigned and enabled slots, expect **12 / 12**. The first test checks nonce 50 and subsequent tests check nonce 1000. Look for `OK nonce=1000` in Serial Monitor. Local tests leave pool counters unchanged.
- **Pool mining.** Enter the Duino-Coin username in **Mining Settings**, select **Mine in pool**, and save. Check **Console** for pool feedback and confirm that the accepted share counter increases.

## Browser update

Use **Settings → Firmware Update** and the application image for the same chip and partition layout. Arduino IDE produces the sketch image via **Sketch → Export Compiled Binary**. In PlatformIO use `.pio/build/<environment>/firmware.bin`. Bootloader, partition-table and merged flash images are for USB flashing. The web updater checks image length, target chip and CRC before finalizing the update.

<a id="web-resources"></a>

## Editing the web interface

The local [web/](web) directory contains the four pages, header, footer, sidebar, stylesheet, JavaScript, Spanish dictionary and [Hydra SVG](web/hydra.svg). English is the default language. The ESP32 serves compressed resources from [HydraWeb.h](HydraWeb.h). A normal upload includes the header and requires no filesystem upload or Python step.

After editing a web resource or changing the version in [Master.h](Master.h), run the local [packer](pack_web.py) from the ESP32 sketch directory, then rebuild the firmware.

~~~sh
python pack_web.py
python pack_web.py --check
~~~

This module can be copied and built independently. The packer reads only its own web folder and uses the Python 3 standard library.

## Troubleshooting

| Symptom | What to check |
| --- | --- |
| `ArduinoJson.h` missing | Extract the complete ESP32 folder, including `src/third_party/ArduinoJson/`. |
| Windows stops at `configure_link_libs.cmd` | See the [core 4.0.0 workaround](#alternative-core-400-on-windows) or use the recommended 3.3.12 core. |
| Settings disappear after restart | Verify that the partition layout includes NVS. Keep flash erase disabled when preserving settings. |
| No workers detected | Check the [board-specific GPIOs](#supported-boards), shared ground, and enabled slots. Run `scan` to locate unassigned workers. |
| OTA update rejected | Check the chip family, application size, and partition layout. Change partition layouts over USB. |

## Source map

| Files | Responsibility |
| --- | --- |
| [BoardProfile.h](src/boards/BoardProfile.h) | Board selection, GPIOs and LED behavior |
| [Master.cpp](Master.cpp), [Jobs.h](Jobs.h) | Scheduling and job handling |
| [I2cMaster.cpp](I2cMaster.cpp), [Link.h](Link.h), [Bus.h](Bus.h) | I²C transfers, recovery and protocol frames |
| [PoolNode.cpp](PoolNode.cpp), [PoolSocket.cpp](PoolSocket.cpp) | Pool discovery and network sessions |
| [DeviceSettings.cpp](DeviceSettings.cpp), [HydraNetwork.cpp](HydraNetwork.cpp) | NVS settings and Wi-Fi |
| [Oled.cpp](Oled.cpp), [HydraConsole.cpp](HydraConsole.cpp) | Display and console |
| [Panel.cpp](Panel.cpp), [WebSettings.cpp](WebSettings.cpp), [web/](web) | HTTP interface, settings and updates |
