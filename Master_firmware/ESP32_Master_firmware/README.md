# ESP32 master firmware

**Version 1.1.3.** The DOIT ESP32 DEVKIT V1 with an ESP-WROOM-32 module is the reference board. The ESP32 requests pool jobs, schedules AVR workers over I²C and submits their results. The workers perform the hashing. Arduino IDE on Windows compiled the original 1.0.0 release with core 3.3.12. A separate Linux build with Arduino CLI and core 4.0.0 succeeded for DOIT ESP32 DEVKIT V1 and NodeMCU-32S. Hardware timing and pool throughput still require bench testing.

## LGT8F328P identification

The [LGT8F328P worker](../../Worker_firmware/LGT8F328P_Worker_firmware/README.md#get_device_info-i²c-v1-extension) and the ATmega328P share signature `1E 95 0F`. The master recognizes LGT8F328P at both clocks when the identification and LGT bits are set (`capabilities & 0x03` equals `0x03`). For older builds without the LGT bit, the same signature selects LGT8F328P at 32 MHz and ATmega328P at 16 MHz. To enable 16 MHz detection, update both devices from this package and restart the master to refresh the cached identity.

For [ATmega328 family worker 1.3.1](../../Worker_firmware/ATmega328P_Worker_firmware/README.md#performance) at 8 or 16 MHz and identified [LGT8F328P worker 1.1.0](../../Worker_firmware/LGT8F328P_Worker_firmware/README.md#performance) at 16 or 32 MHz, the dashboard, serial log and pool submission use the same inferred attempt count. Other profiles retain the previous calculation. The answer and elapsed time pass through unchanged. This requires no additional I²C reads.

## Board and pin selection

| Board or module | Arduino IDE board | PlatformIO environment | SDA | SCL |
| --- | --- | --- | ---: | ---: |
| DOIT DevKit V1, WROOM-32 | DOIT ESP32 DEVKIT V1 | `esp32_devkit_v1` | GPIO21 | GPIO22 |
| Generic ESP32-WROOM-32 development board | ESP32 Dev Module | `esp32_wroom` | GPIO21 | GPIO22 |
| NodeMCU-32S | NodeMCU-32S | `nodemcu_32s` | GPIO21 | GPIO22 |
| ESP32-S2-Saola-1 | ESP32S2 Dev Module | `esp32s2_saola_1` | GPIO8 | GPIO9 |
| ESP32-S3-DevKitC-1, N8 | ESP32S3 Dev Module | `esp32s3_devkitc_1` | GPIO8 | GPIO9 |
| ESP32-C3-DevKitM-1 | ESP32C3 Dev Module | `esp32c3_devkitm_1` | GPIO4 | GPIO5 |

One sketch serves all six profiles. Choose the board matching your hardware and rebuild for each chip family. [BoardProfile.h](src/boards/BoardProfile.h) selects a GPIO list from the compiler target. **Settings → General Settings** lets you reassign SDA and SCL and enable the Wi-Fi indicator when the Arduino variant defines a usable LED. The indicator starts disabled. Both the DOIT V1 and NodeMCU-32S variants define GPIO2 for the LED. Addressable LED wiring can differ between revisions of S2, S3 and C3 boards. Match the selected variant to your actual board if you enable the LED.

## Wiring and first test

1. Disconnect power and remove the old master from the I²C bus. For the DevKit V1 connect **GPIO21 → PCB SDA**, **GPIO22 → PCB SCL** and **GND → PCB GND**. Use 3.3 V pull-ups on the ESP32 side. If the PCB pulls either line to 5 V, use a bidirectional I²C level shifter. Use the PCB's existing power supply for the workers.
2. Upload the ESP32 sketch over USB. Open Serial Monitor at **115200 baud**. On an unconfigured board, join **I2C Hydra Miner** and open `http://192.168.4.1/settings`.
3. Start in **Local diagnostics**. The default configuration enables 12 slots at a nominal 100 kHz. With 12 preassigned workers, check the Dashboard for **12 / 12**, MCU identification and fresh rates for each slot. W01–W12 are `0x10`–`0x1B`. Assigned addresses reside in AVR EEPROM and survive a master replacement.
4. Configure the router under **Network Settings → Wi-Fi Network**. Under **Mining Settings**, enter your Duino-Coin username, select **Mine in pool** and save. Open **Console** and verify a pool acknowledgement and an increment in accepted shares. Local test results do not increment pool counters.
5. If fitted, enable the SSD1306 OLED at `0x3C` or `0x3D` under **Other Settings**. Check the SSIDs, IP addresses, worker count and total H/s. The refresh interval can be set to 1–5 seconds.

For new or unassigned chips, follow the address instructions in the [AVR worker guide](../../Worker_firmware/README.md). Serial commands are `scan`, `assign 1` through `assign 36`, and `start` to resume I²C after a watchdog reset. Only one unassigned worker may be present when assigning an address.

## Arduino IDE

1. In **Preferences → Additional Boards Manager URLs**, add the [Espressif boards index](https://espressif.github.io/arduino-esp32/package_esp32_index.json).
2. In **Boards Manager**, install the recommended version, **esp32 by Espressif Systems 3.3.12**. Extract the entire project into a fresh folder. The [ArduinoJson 7.4.3 single header](src/third_party/ArduinoJson/ArduinoJson-v7.4.3.h) and its [MIT license](src/third_party/ArduinoJson/LICENSE.txt) ship with the sketch. The ESP32 build needs no Library Manager installation.
3. Open [ESP32_Master_firmware.ino](ESP32_Master_firmware.ino), select the board in the table and the USB port. Keep the selected board's default CPU and flash timing. For **DOIT ESP32 DEVKIT V1** or **NodeMCU-32S**, use the variant's default 4 MB partition layout. For the generic ESP32, S2, S3 and C3 profiles choose **Minimal SPIFFS (1.9MB APP with OTA/128KB SPIFFS)** and the flash size fitted to the board. The S3 N8 profile uses 8 MB. The reference classic, S2 and C3 boards use 4 MB.
4. Click **Verify**, then **Upload**. The console reports actual program size and static RAM. The HTML, translations and OLED font are embedded. Configuration uses NVS.

The DOIT and NodeMCU variants have a 1,310,720-byte application limit in this core. If a WROOM-32 build exceeds that limit, select **ESP32 Dev Module** and **Minimal SPIFFS** for 1,966,080 bytes per OTA slot. Flash via USB when changing partition layouts. The generic variant can expose a different built-in LED mapping.

If Arduino IDE still reports a missing `ArduinoJson.h`, close the previous sketch and open this copy. Check that [Master.h](Master.h) reports 1.1.3 and that [PoolNode.cpp](PoolNode.cpp) includes the header under `src/third_party/ArduinoJson/`. Keep the entire `src/` tree with the sketch. Extracting into a fresh directory also avoids stale copies of `Network.cpp` and `Console.cpp`, renamed to `HydraNetwork.cpp` and `HydraConsole.cpp` to avoid header-name conflicts with the board package.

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

For the other profiles use `esp32:esp32:nodemcu-32s`, `esp32:esp32:esp32:PartitionScheme=min_spiffs`, `esp32:esp32:esp32s2:PartitionScheme=min_spiffs,FlashSize=4M`, `esp32:esp32:esp32s3:PartitionScheme=min_spiffs,FlashSize=8M` or `esp32:esp32:esp32c3:PartitionScheme=min_spiffs,FlashSize=4M`.

## PlatformIO

Open this sketch directory for a **DevKit V1** default, or open the full project and explicitly choose the environment from the table. Both use the same [board definitions](boards.ini), pinned to Espressif32 6.12.0 (Arduino-ESP32 2.0.17). PlatformIO installs its own core separately from Arduino IDE and uses the same bundled ArduinoJson header. Select **Project Tasks → environment → Build / Upload**, or run:

~~~sh
pio run -e esp32_devkit_v1
pio run -e esp32_devkit_v1 -t upload --upload-port COM5
pio device monitor -b 115200 -p COM5
~~~

## Runtime and updates

- **Network.** Without a saved SSID the setup AP starts immediately. A configured station that stays offline for 30 seconds also opens the AP. The master retries the station roughly once per minute. **Always Active** keeps the AP accessible after the router connects. Wi-Fi scan, manual IPv4 and DHCP are available in the bilingual web panel.
- **Mining.** Local and pool modes use the existing AVR wire protocol v1, including CRC checks and cached device identification. The ESP32 supports 36 configured slots. It budgets pool TCP sessions from the SDK's socket and TCP limits, reserving four for other services. With 16 sockets and 16 active TCP connections, this budget permits up to 12 pool sessions. The actual limit depends on the SDK configuration. When additional workers wait, sessions rotate after pool feedback. Waiting for a session reduces the time spent hashing. Counts and accepted/rejected shares are tracked per slot.
- **Pool selection.** Automatic selection uses DNS, NTP and HTTPS with the bundled trust anchors. A manual node uses the specified hostname and TCP port. The console records pool feedback and round-trip time.
- **OTA.** Use **Settings → Firmware Update** and the application image for the same chip and partition layout. Arduino IDE produces the sketch image via **Sketch → Export Compiled Binary**. In PlatformIO use `.pio/build/<environment>/firmware.bin`. Bootloader, partition-table and merged flash images are for USB flashing. The web updater checks image length, target chip and CRC before finalizing the update.
- **Settings and recovery.** Network, mining, GPIO and OLED settings are stored in ESP32 NVS. The station and DUCO accounts start blank. **Reboot & Restore** resets controller settings independently of worker addresses.

## Web resources

The local [web/](web) directory contains the four pages, header, footer, sidebar, stylesheet, JavaScript, Spanish dictionary and [Hydra SVG](web/hydra.svg). English is the default language. The ESP32 serves compressed resources from [HydraWeb.h](HydraWeb.h). A normal upload includes the header and requires no filesystem upload or Python step.

After editing a web resource or changing the version in [Master.h](Master.h), run the local [packer](pack_web.py) from the ESP32 sketch directory, then rebuild the firmware.

~~~sh
python pack_web.py
python pack_web.py --check
~~~

This module can be copied and built independently. The packer reads only its own web folder and uses the Python 3 standard library.
