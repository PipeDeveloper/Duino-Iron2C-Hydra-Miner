# ATmega168 / ATmega168A / ATmega168P / ATmega168PA worker firmware

**Worker 1.2.0 · ESP8266 and ESP32 masters · Hydra I²C protocol v1**

The same sketch supports the ATmega168 and ATmega168A (non-P) and the ATmega168P and ATmega168PA (P) with a **16 MHz external crystal** or the **8 MHz internal RC oscillator**. Select the variant marked on the chip. Each worker occupies one I²C slot.

## Before compiling

- Extract [ATmega168_Worker_firmware.ino](ATmega168_Worker_firmware.ino) and its folder into a **clean directory**. Keep the two uppercase `.S` files, headers, [boards.ini](boards.ini) and [platformio.ini](platformio.ini) together. Remove `Worker.cpp`, `duco_hash.cpp` and `sha1_rounds.S` if upgrading a 1.1.0 folder in place.
- Match the installed clock, supply voltage and fuses to the board. The worker accepts `F_CPU = 16000000` or `8000000`. A mismatch affects elapsed times and the rate displayed by the master.
- Edit [Config.h](Config.h) before building. The defaults are `WORKER_SLOT 0`, `LED_PIN 5` (D13), `LED_ACTIVE_LOW 0` and `WDT_EN 1`.
- The hardware watchdog is **enabled by default** with a nominal **4 s** timeout. Use a bootloader that handles watchdog resets. Setting `WDT_EN 0` clears the watchdog reset flag and requests watchdog shutdown at application startup. The `WDTON` fuse must be unprogrammed for this to work. A bootloader that resets before handing control to the application must be fixed separately.

## Wiring, address and first test

| Signal | Arduino / MiniCore | ATmega168 family port | ESP8266 master default | ESP32 DevKit V1 default |
| --- | --- | --- | --- | --- |
| SDA | A4 | PC4 | GPIO4 | GPIO21 |
| SCL | A5 | PC5 | GPIO5 | GPIO22 |
| Status LED | D13 (`LED_BUILTIN`) | PB5 / SCK | — | — |
| Ground | GND | GND | GND | GND |

**Keep `LED_PIN 5` for D13.** This setting selects bit 5 of `PORTB`. On the PDIP-28 package the LED uses pin 19, SDA uses pin 27 and SCL uses pin 28. Connect both ground pins (8 and 22). Check the [Microchip pin diagrams and TWI electrical characteristics](https://ww1.microchip.com/downloads/en/DeviceDoc/ATmega48A-PA-88A-PA-168A-PA-328-P-DS-DS40002061A.pdf) for other packages.

Use the GPIOs selected in **General Settings**. Start at **100 kHz**. Connect both grounds and power both VCC and AVCC on the AVR. **Use a bidirectional I²C level shifter between a 5 V worker and a 3.3 V master**, with pull-ups to each side's supply. The worker disables its internal SDA and SCL pull-ups. With VCC at 5 V, the TWI input-high specification of 0.7 × VCC requires 3.5 V. A direct 3.3 V pull-up falls below that minimum. Keep 5 V off the ESP pins. See [Hardware](../../README.md#hardware).

### Worker addresses

Edit **[Config.h](Config.h)** in this worker's sketch folder **before compiling**. The default is the shared-image setting.

~~~cpp
#define WORKER_SLOT 0
~~~

| Setting | What to do |
| --- | --- |
| `0` · shared image | Upload the same firmware to every chip. Each worker loads its address from EEPROM (automatically migrating legacy slots `1`–`12` from byte `0` if `0x1FE`/`0x1FF` are unassigned). A blank worker listens at `0x30` until assigned. |
| `1`–`36` · fixed slot | Replace `0` with an unused slot number, rebuild and upload to the intended chip. For example, `#define WORKER_SLOT 1` sets W01 to `0x10` at startup. Give each chip on the bus a different slot. |

W01–W32 use `0x10`–`0x2F`. W33–W36 use `0x31`–`0x34`. The master reserves `0x30` for assignment. The last two EEPROM bytes (`0x1FE`, `0x1FF`) store the address and its bitwise complement.

Connect only **one unassigned worker** at a time. Open the master’s serial monitor at **115200 baud** with a **newline** terminator. Send `scan` first. If the worker already has a valid address, skip assignment. For a blank worker at `0x30` and an unused W01 slot, the complete sequence is

~~~text
scan
assign 1
scan
~~~

Wait for each command to finish. The address should change from `0x30` to `0x10`. Power-cycle the worker and scan once more to confirm the saved address.

### First test

1. On the master, open **Settings → Mining Settings → Workers**. Set **Worker count** to the highest assigned slot, enable the relevant slots and save.
2. Open **Dashboard → Workers**. Check the model (`ATmega168/168A` or `ATmega168P/PA`) and firmware **1.2.0**. The status LED on D13 flashes twice at startup (`100 ms` ON / `150 ms` OFF). For an active-low LED, set `LED_ACTIVE_LOW` to `1` in [Config.h](Config.h) before uploading.
3. Select **Mining Settings → Mining → Operating mode → Local diagnostics** and save. This setting applies to the whole rig. The master runs a nonce-50 warm-up and then repeats nonce 1000. Look for `W01 OK nonce=1000` on the master's serial monitor when using the example slot.
4. Return to **Mine in pool** and save to resume pool jobs. A single worker LED flash marks the master's first complete I²C read of a solved job. Check the master's **Console** for pool acceptance.

## Arduino IDE

1. In Arduino IDE 2, add the [MiniCore package index](https://mcudude.github.io/MiniCore/package_MCUdude_MiniCore_index.json) in **Preferences → Additional Boards Manager URLs**, then install **MiniCore 3.1.3** in **Boards Manager**.
2. Select **MiniCore → ATmega168** and choose the variant from the table below.
3. Match the clock to **External 16 MHz** or **Internal 8 MHz**. Enable LTO and select **EEPROM retained**. Select **Yes (UART0)** for an existing compatible bootloader or **No bootloader** for ISP.
4. Click **Verify**. Check the sketch against the available application space. MiniCore 3.1.3 allows **16,000 B** with UART0. A 512 B bootloader leaves **15,872 B**. ISP with no bootloader provides **16,384 B**.
5. For serial upload, select the port and click **Upload**. For ISP, select the programmer and use **Sketch → Upload Using Programmer**.

| Chip marking | MiniCore variant | CLI variant |
| --- | --- | --- |
| ATmega168 or ATmega168A | 168 / 168A | `modelNonP` |
| ATmega168P or ATmega168PA | 168P / 168PA | `modelP` |

For a new chip or a deliberate clock change, **Tools → Burn Bootloader** applies the selected fuses over ISP, including when **No bootloader** is selected. Check the worker address after programming. The ATmega168PB requires a separate target and is outside this sketch's supported variants.

## Arduino CLI

Run these commands from the sketch directory. Add the board index once and install the same MiniCore version as in Arduino IDE.

~~~sh
arduino-cli config add board_manager.additional_urls https://mcudude.github.io/MiniCore/package_MCUdude_MiniCore_index.json
arduino-cli core update-index
arduino-cli core install MiniCore:avr@3.1.3
~~~

**External 16 MHz with UART0.** Replace `COM6` with your serial adapter port. Choose the command pair for your chip.

~~~sh
# ATmega168 / 168A
arduino-cli compile --fqbn MiniCore:avr:168:variant=modelNonP,clock=16MHz_external,bootloader=uart0,eeprom=keep,LTO=Os_flto --output-dir build/modelNonP_16 .
arduino-cli upload --fqbn MiniCore:avr:168:variant=modelNonP,clock=16MHz_external,bootloader=uart0,eeprom=keep,LTO=Os_flto --port COM6 --input-dir build/modelNonP_16 .

# ATmega168P / 168PA
arduino-cli compile --fqbn MiniCore:avr:168:variant=modelP,clock=16MHz_external,bootloader=uart0,eeprom=keep,LTO=Os_flto --output-dir build/modelP_16 .
arduino-cli upload --fqbn MiniCore:avr:168:variant=modelP,clock=16MHz_external,bootloader=uart0,eeprom=keep,LTO=Os_flto --port COM6 --input-dir build/modelP_16 .
~~~

**Internal 8 MHz with USBasp.** Set the clock fuses before uploading. Choose the command pair for your chip.

~~~sh
# ATmega168 / 168A
arduino-cli compile --fqbn MiniCore:avr:168:variant=modelNonP,clock=8MHz_internal,bootloader=no_bootloader,eeprom=keep,LTO=Os_flto --output-dir build/modelNonP_8 .
arduino-cli upload --fqbn MiniCore:avr:168:variant=modelNonP,clock=8MHz_internal,bootloader=no_bootloader,eeprom=keep,LTO=Os_flto --programmer usbasp --input-dir build/modelNonP_8 .

# ATmega168P / 168PA
arduino-cli compile --fqbn MiniCore:avr:168:variant=modelP,clock=8MHz_internal,bootloader=no_bootloader,eeprom=keep,LTO=Os_flto --output-dir build/modelP_8 .
arduino-cli upload --fqbn MiniCore:avr:168:variant=modelP,clock=8MHz_internal,bootloader=no_bootloader,eeprom=keep,LTO=Os_flto --programmer usbasp --input-dir build/modelP_8 .
~~~

For external 16 MHz over ISP, use `clock=16MHz_external` in both ISP commands. An empty `.eep` file is expected because the worker writes its address at runtime.

## PlatformIO

Open the [repository root](../../platformio.ini) or the [worker folder](platformio.ini). Both use [boards.ini](boards.ini) with `platformio/atmelavr@5.1.0`, MiniCore, LTO and USBasp. In **Project Tasks**, choose the environment matching your hardware, then **General → Build** or **Upload**.

| Environment | Clock | Selection |
| --- | --- | --- |
| `worker_atmega168p_16` | 16 MHz external | ATmega168P / 168PA, default in this folder |
| `worker_atmega168_16` | 16 MHz external | ATmega168 / 168A |
| `worker_atmega168p_8` | 8 MHz internal | ATmega168P / 168PA |
| `worker_atmega168_8` | 8 MHz internal | ATmega168 / 168A |

From the root, always select a worker environment. The root default is the `master_esp8266_wemos_d1_mini` master. Choose one pair of commands for your chip and oscillator.

~~~sh
# ATmega168P / 168PA @ 16 MHz external (default)
pio run -e worker_atmega168p_16
pio run -e worker_atmega168p_16 -t upload

# ATmega168 / 168A @ 16 MHz external
pio run -e worker_atmega168_16
pio run -e worker_atmega168_16 -t upload

# ATmega168P / 168PA @ 8 MHz internal RC
pio run -e worker_atmega168p_8
pio run -e worker_atmega168p_8 -t upload

# ATmega168 / 168A @ 8 MHz internal RC
pio run -e worker_atmega168_8
pio run -e worker_atmega168_8 -t upload
~~~

The build sets `F_CPU`. Configure the oscillator and fuses separately. Both project files select `worker_twi.S` and `duco_hash_mega168.S`. The worker provides its own `main()` and interrupt handlers.

## Performance

**Compiled memory use.** These local builds used `WORKER_SLOT 0`, `WDT_EN 1`, `LED_ACTIVE_LOW 0`, AVR-GCC 7.3.0 and LTO. Arduino CLI 1.6.0 used MiniCore 3.1.3, UART0 for 16 MHz and no bootloader for 8 MHz. PlatformIO Core 6.1.19 used Atmel AVR 5.1.0, MiniCore 3.0.2 and USBasp at both clocks.

| Chip | Clock | Arduino CLI flash | PlatformIO flash | Static SRAM | Before stack use |
| --- | --- | ---: | ---: | ---: | ---: |
| ATmega168 / 168A | 16 MHz external | 14,782 / 16,000 B | 14,782 / 16,384 B | 648 / 1,024 B | 376 B |
| ATmega168P / 168PA | 16 MHz external | 14,782 / 16,000 B | 14,782 / 16,384 B | 648 / 1,024 B | 376 B |
| ATmega168 / 168A | 8 MHz internal | 14,782 / 16,384 B | 14,782 / 16,384 B | 648 / 1,024 B | 376 B |
| ATmega168P / 168PA | 8 MHz internal | 14,782 / 16,384 B | 14,782 / 16,384 B | 648 / 1,024 B | 376 B |

All four profiles compiled without warnings. For each profile the application HEX files matched byte for byte across Arduino CLI, the standalone PlatformIO project and the root PlatformIO project. The PlatformIO registry mirror was unavailable during validation. The local build used checksum-verified upstream MiniCore 3.0.2 and SCons 4.8.1 packages. Arduino CLI also compiled each profile with `WDT_EN 0` (14,778 B flash, 648 B SRAM).

The default build leaves **1,218 B** with MiniCore UART0, **1,090 B** with a 512 B bootloader and **1,602 B** with no bootloader. The TWI and engine objects contribute 1,594 B and 13,056 B of program code. The linked application includes 132 B of startup and vector code. Static SRAM includes section alignment. A provisional **28 B** stack allowance including the TWI interrupt leaves approximately **348 B**. This is a static estimate. Peak stack usage on hardware remains unmeasured.

**Simulation supplied for the earlier v3 source.** These figures predate the changes to I²C staging and watchdog setup. The same engine is included here. The table preserves the original simulation results for comparison. No new hashrate or physical hardware measurement was made for the corrected build.

| Clock | Final nonce | Cycles per hash | Median compute time | Net simulated H/s | Reported to master |
| --- | ---: | ---: | ---: | ---: | ---: |
| 16 MHz external | 1,000 | 3,988.4 | 0.249523 s | **4,011.7** | 4,013.0 |
| 8 MHz internal | 1,000 | 4,004.9 | 0.501108 s | **1,997.6** | 1,998.2 |
| 16 MHz external | 20,003 | 3,974.6 | — | **4,025.6** | — |
| 8 MHz internal | 20,003 | 3,991.5 | — | **2,004.3** | — |

The original simulation used 100 kHz I²C, a 25 ms polling interval and the watchdog enabled. Nonce 1,000 represents 1,001 attempts including zero. A dash indicates a value that was not supplied.

**Controller tests.** AVR-GDB's instruction simulator exercised the compiled TWI handler by injecting register states. Checks covered identification, status CRC, rejected transfers, preservation of the previous job and publication of a complete replacement. Timeout checks used the watchdog-off profile. These checks do not measure physical bus timing, electrical behavior or watchdog resets.

[Compare all workers](../README.md#program-flash-and-hashrate) · [Measure H/s on hardware](../README.md#measuring-hs-on-a-physical-worker)

## Engine Protocol and Source

The master sends `BEGIN` (28 bytes), `TAIL` (24 bytes) and `START` (24 bytes). The worker validates frame lengths, CRC-8, command order, a matching nonzero job ID and a limit in the range 0–65,500. During loading, a status read returns `Loading` with the pending ID. The previous job can keep running. Only a complete, valid `START` replaces it.

An invalid transfer, bus error, stalled SCL (about 100 ms without progress) or a missing continuation discards the pending upload. The continuation timeout is approximately 1.05–1.31 s at 16 MHz and 1.05–1.57 s at 8 MHz. Retry from `BEGIN`. The previous job or its completed result remains available.

The 19-byte little-endian status packet is latched for each read. Bytes 10–13 contain `computeUs`, bytes 14–17 contain `idleMs` and byte 18 holds the CRC-8. Timer1 runs at `F_CPU / 64` with a software overflow counter. The worker counts 250 ticks per millisecond at 16 MHz or 125 at 8 MHz. The first job reports zero idle time.

### GET_DEVICE_INFO (I²C v1 extension)

Write `05 1B` (opcode and CRC), send STOP or a repeated START, then read 13 bytes. CRC-8 uses polynomial `0x07`, MSB first, no reflection, initial value `0x00` and final XOR `0x00`. NACK the final byte and send STOP. The first read after the request returns identification. Subsequent reads return normal mining status. A new write cancels a pending selection.

| Bytes (zero-based) | Meaning |
| --- | --- |
| 0–2 | MCU signature (`1E 94 06` for ATmega168 / 168A or `1E 94 0B` for ATmega168P / 168PA) |
| 3–6 | Configured `F_CPU` in Hz, unsigned 32-bit little-endian |
| 7–9 | Worker firmware major, minor and patch (`01 02 00`) |
| 10 | I²C protocol version (`01`) |
| 11 | Capabilities (`01` for identification support, bits 1–7 reserved) |
| 12 | CRC-8 over bytes 0–11 (poly `0x07`, init/xorout `0x00`) |

**16 MHz identification replies**

~~~text
ATmega168 / 168A   @ 16 MHz:  1E 94 06  00 24 F4 00  01 02 00  01  01  03
ATmega168P / 168PA @ 16 MHz:  1E 94 0B  00 24 F4 00  01 02 00  01  01  85
~~~

**8 MHz identification replies**

~~~text
ATmega168 / 168A   @  8 MHz:  1E 94 06  00 12 7A 00  01 02 00  01  01  9C
ATmega168P / 168PA @  8 MHz:  1E 94 0B  00 12 7A 00  01 02 00  01  01  1A
~~~

### Source files

| File | Role |
| --- | --- |
| [ATmega168_Worker_firmware.ino](ATmega168_Worker_firmware.ino) | Sketch entry point calling `initWorker` and `serviceWorker` |
| [Config.h](Config.h) | Slot selection, LED port bit and polarity, and watchdog switch (`WDT_EN`) |
| [Worker.h](Worker.h) | Firmware version (`1.2.0`) and `extern "C"` entry declarations |
| [duco_hash.h](duco_hash.h) | Shared workspace declaration. The assembly routines use a private calling convention. |
| [worker_twi.S](worker_twi.S) | Entry point, TWI interrupt handler, EEPROM addressing, Timer1, watchdog and LED |
| [duco_hash_mega168.S](duco_hash_mega168.S) | ATmega168 job processing engine |
| [Bus.h](Bus.h) | Command IDs, wire layout, slot mapping and CRC-8 definitions |
| [platformio.ini](platformio.ini) | Standalone project, default profile and source filter |
| [boards.ini](boards.ini) | Four shared profiles for the non-P and P variants at both clocks |

[ESP8266 master guide](../../Master_firmware/ESP8266_Master_firmware/README.md) · [ESP32 master guide](../../Master_firmware/ESP32_Master_firmware/README.md) · [Upstream Duino-Coin license](../../LICENSE-Duino-Coin.txt)
