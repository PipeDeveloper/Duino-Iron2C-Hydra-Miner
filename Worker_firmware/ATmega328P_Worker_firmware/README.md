# ATmega328 / ATmega328P / ATmega328PB worker firmware

**Worker 1.3.1 · ESP8266 and ESP32 masters · Hydra I²C protocol v1**

One sketch supports the ATmega328 / 328A, ATmega328P / 328PA and ATmega328PB. Use a **16 MHz external crystal** or the **8 MHz internal RC oscillator** with MiniCore. The Uno R3 and classic Nano profiles run at 16 MHz. Each worker occupies one I²C slot. The ATmega328PB uses TWI0.

## Before compiling

- Extract the complete [ATmega328P_Worker_firmware.ino](ATmega328P_Worker_firmware.ino) sketch folder into a **clean directory**. This version has two assembly files with an uppercase `.S` extension. Leftover `Worker.cpp`, `duco_hash.cpp`, `sha1_rounds.S` or `sha1_delta.S` from a previous installation can cause duplicate symbols.
- Match the clock, supply and fuses to the hardware. The build accepts `F_CPU` values of 16,000,000 and 8,000,000 Hz. The worker reports the configured clock. A mismatch affects timing and H/s.
- Set the slot, LED and watchdog in [Config.h](Config.h). The defaults are `WORKER_SLOT 0`, `LED_PIN 5` and `LED_ACTIVE_LOW 0`.
- Use PB0–PB5 for the LED at 16 MHz. The external crystal occupies PB6 and PB7.
- The **four-second watchdog** is enabled by default for MiniCore and the Uno R3. PlatformIO enables it for Nano Optiboot and disables it for Nano Old Bootloader.
- Arduino IDE and Arduino CLI use the same board macro for both classic Nano bootloaders. The watchdog defaults to off for both. Keep it off for **Old Bootloader**. With confirmed Optiboot, you can add `#define WDT_EN 1` immediately before `#ifndef WDT_EN` in [Config.h](Config.h) for that build.
- Early startup clears the watchdog reset flag in `.init3` before clearing `.bss`. The linked image exposes `hydra_wdt_4s` or `hydra_wdt_off` to identify the selected policy. This symbol does not verify the physical fuse settings. Leave the `WDTON` fuse unprogrammed for software control. A bootloader that resets before handing control to the application requires a bootloader change.

## Wiring, address and first test

| Signal | Arduino / MiniCore | ATmega328 family port | ESP8266 master default | ESP32 DevKit V1 default |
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
| `0` · shared image | Upload the same firmware to every chip. Each worker loads its address from EEPROM (automatically migrating legacy slots `1`–`12` from byte `0` if `0x3FE`/`0x3FF` are unassigned). A blank worker listens at `0x30` until assigned. |
| `1`–`36` · fixed slot | Replace `0` with an unused slot number, rebuild and upload to the intended chip. For example, `#define WORKER_SLOT 1` sets W01 to `0x10` at startup. Give each chip on the bus a different slot. |

W01–W32 use `0x10`–`0x2F`. W33–W36 use `0x31`–`0x34`. The master reserves `0x30` for assignment. The last two EEPROM bytes (`0x3FE`, `0x3FF`) store the address and its bitwise complement. A fixed-slot build writes the address at startup. Switching back to `WORKER_SLOT 0` keeps that address if EEPROM is retained.

Connect only **one unassigned worker** at a time. Open the master’s serial monitor at **115200 baud** with a **newline** terminator. Send `scan` first. If the worker already has a valid address, skip assignment. For a blank worker at `0x30` and an unused W01 slot, the complete sequence is

~~~text
scan
assign 1
scan
~~~

Wait for each command to finish. The address should change from `0x30` to `0x10`. Power-cycle the worker and scan once more to confirm the saved address.

### First test

1. On the master, open **Settings → Mining Settings → Workers**. Set **Worker count** to the highest assigned slot, enable the relevant slots and save.
2. Open **Dashboard → Workers**. Check the model (`ATmega328`, `ATmega328P` or `ATmega328PB`) and firmware **1.3.1**. The status LED on D13 flashes twice at startup (`100 ms` ON / `150 ms` OFF). For an active-low LED, set `LED_ACTIVE_LOW` to `1` in [Config.h](Config.h) before uploading.
3. Select **Mining Settings → Mining → Operating mode → Local diagnostics** and save. This setting applies to the whole rig. The master runs a nonce-50 warm-up and then repeats nonce 1000. Look for `W01 OK nonce=1000` on the master's serial monitor when using the example slot.
4. Return to **Mine in pool** and save to resume pool jobs. A single worker LED flash marks the master's first complete I²C read of a solved job. Check the master's **Console** for pool acceptance.

## Arduino IDE

Open [ATmega328P_Worker_firmware.ino](ATmega328P_Worker_firmware.ino) in Arduino IDE 2. Select the board that matches the chip and bootloader.

| Hardware | Package and selection | Clock | Upload |
| --- | --- | --- | --- |
| Classic Nano with legacy bootloader | Arduino AVR Boards 1.8.6 → Arduino Nano → **ATmega328P (Old Bootloader)** | 16 MHz | USB serial, 57600 baud |
| Classic Nano with Optiboot | Arduino AVR Boards 1.8.6 → Arduino Nano → **ATmega328P** | 16 MHz | USB serial, 115200 baud |
| Uno R3 | Arduino AVR Boards 1.8.6 → Arduino Uno | 16 MHz | USB serial, 115200 baud |
| ATmega328 / 328A | MiniCore 3.1.3 → ATmega328 → 328 / 328A | External 16 MHz or internal 8 MHz | UART0 or ISP |
| ATmega328P / 328PA | MiniCore 3.1.3 → ATmega328 → 328P / 328PA | External 16 MHz or internal 8 MHz | UART0 or ISP |
| ATmega328PB | MiniCore 3.1.3 → ATmega328 → 328PB | External 16 MHz or internal 8 MHz | UART0 or ISP |

1. Install the selected package in **Boards Manager**. For MiniCore, add the [MiniCore package index](https://mcudude.github.io/MiniCore/package_MCUdude_MiniCore_index.json) under **Preferences → Additional Boards Manager URLs** first.
2. For MiniCore, select the physical clock, LTO enabled, EEPROM retained and **Yes (UART0)** for a compatible bootloader or **No bootloader** for ISP. For a new chip or an intentional clock change, use a suitable ISP programmer and **Tools → Burn Bootloader** to apply the fuses. This can erase the existing application. A stock Nano or Uno with the correct bootloader needs no fuse change.
3. Click **Verify** and record the flash and SRAM totals. For serial upload, select the port and click **Upload**. For ISP, choose the programmer and **Sketch → Upload Using Programmer**. Check the worker address after programming.

## Arduino CLI

Run these commands from the sketch directory. Replace `COM7` with the actual port. For a classic Nano with the **old bootloader** use

~~~sh
arduino-cli core update-index
arduino-cli core install arduino:avr@1.8.6
arduino-cli compile --fqbn arduino:avr:nano:cpu=atmega328old --output-dir build/nano_old .
arduino-cli upload --fqbn arduino:avr:nano:cpu=atmega328old --port COM7 --input-dir build/nano_old .
~~~

Use `arduino:avr:nano:cpu=atmega328` for the Nano with Optiboot or `arduino:avr:uno` for the Uno R3. Use matching board IDs and output directories for both commands.

For **MiniCore**, install the core and choose the example matching your hardware.

~~~sh
arduino-cli config add board_manager.additional_urls https://mcudude.github.io/MiniCore/package_MCUdude_MiniCore_index.json
arduino-cli core update-index
arduino-cli core install MiniCore:avr@3.1.3

# ATmega328P, external 16 MHz, installed UART0 bootloader
arduino-cli compile --fqbn MiniCore:avr:328:variant=modelP,clock=16MHz_external,bootloader=uart0,eeprom=keep,LTO=Os_flto --output-dir build/p16 .
arduino-cli upload --fqbn MiniCore:avr:328:variant=modelP,clock=16MHz_external,bootloader=uart0,eeprom=keep,LTO=Os_flto --port COM7 --input-dir build/p16 .

# ATmega328P, internal 8 MHz, USBasp
arduino-cli compile --fqbn MiniCore:avr:328:variant=modelP,clock=8MHz_internal,bootloader=no_bootloader,eeprom=keep,LTO=Os_flto --output-dir build/p8 .
arduino-cli upload --fqbn MiniCore:avr:328:variant=modelP,clock=8MHz_internal,bootloader=no_bootloader,eeprom=keep,LTO=Os_flto --programmer usbasp --input-dir build/p8 .
~~~

Replace `variant=modelP` in both commands with `variant=modelNonP` for the ATmega328 / 328A or `variant=modelPB` for the ATmega328PB.

## PlatformIO

Open the repository root or this sketch directory and select **Project Tasks → environment → General → Build**. Both projects use [boards.ini](boards.ini). The standalone default is `worker_atmega328p_16`. The repository default remains the ESP8266 master.

| Hardware | 16 MHz | 8 MHz | Upload | Watchdog |
| --- | --- | --- | --- | --- |
| ATmega328P / 328PA | `worker_atmega328p_16` | `worker_atmega328p_8` | USBasp | 4 s |
| ATmega328 / 328A | `worker_atmega328_16` | `worker_atmega328_8` | USBasp | 4 s |
| ATmega328PB | `worker_atmega328pb_16` | `worker_atmega328pb_8` | USBasp | 4 s |
| Uno R3 / Nano Optiboot | `worker_atmega328p_16_uno` / `worker_atmega328p_16_nano` | — | USB serial | 4 s |
| Nano Old Bootloader | `worker_atmega328p_16_nano_old` | — | USB serial | Off |

~~~sh
# ATmega328P / 328PA, external 16 MHz (default)
pio run -e worker_atmega328p_16
pio run -e worker_atmega328p_16 -t upload

# ATmega328P / 328PA, internal 8 MHz
pio run -e worker_atmega328p_8
pio run -e worker_atmega328p_8 -t upload
~~~

For a serial board, use its environment and append `--upload-port COM7` to the upload command. Replace `COM7` with the actual port.

Choose one matching environment. Setting `board_build.f_cpu` does not program the fuses. ISP uploads can erase an installed bootloader. The source filters select `worker_twi.S` and `duco_hash_mega328.S` directly. The runtime in `worker_twi.S` supplies `main`. PlatformIO builds only the two assembly files. Arduino IDE and CLI also process the C++ header checks through the sketch. Run both build workflows when changing the headers.

## Performance

**Measured on hardware.** One ATmega328P worker reached **4,190–4,215 H/s** in the reported hardware test. The range describes a single worker. The 8 MHz figures below come from simulation.

**Local build sizes with `WORKER_SLOT 0`.** Arduino CLI and PlatformIO produced the same application sizes for all nine profiles. Each build uses **748 / 2,048 B (36.5%)** of static SRAM, leaving **1,300 B** for the stack and other runtime use. The table groups profiles by the application space available after reserving room for the selected bootloader.

| Board or MCU | Clock | Program flash / limit | Flash free |
| --- | --- | ---: | ---: |
| ATmega328 / 328A / 328P / 328PA, ISP | 16 or 8 MHz | 23,812 / 32,768 B (72.7%) | 8,956 B |
| ATmega328PB, ISP | 16 or 8 MHz | 23,888 / 32,768 B (72.9%) | 8,880 B |
| ATmega328 / 328A / 328P / 328PA, MiniCore UART0 | 16 MHz | 23,812 / 32,384 B (73.5%) | 8,572 B |
| ATmega328PB, MiniCore UART0 | 16 MHz | 23,888 / 32,384 B (73.8%) | 8,496 B |
| Uno R3, Optiboot | 16 MHz | 23,812 / 32,256 B (73.8%) | 8,444 B |
| Classic Nano, either bootloader | 16 MHz | 23,812 / 30,720 B (77.5%) | 6,908 B |

ISP limits assume a chip without a bootloader. Both classic Nano profiles reserve 2,048 B in the selected board packages. Selecting a fixed slot changes the startup code. On Nano Old Bootloader, slot 4 used 23,772 B of flash and the same 748 B of static SRAM.

**Watchdog simulation.** A forced stall in simavr triggered a watchdog reset in all 15 application builds with the watchdog enabled. Each reached the worker loop again with the unassigned I²C address (`0x30`) restored in the address register. The three Nano builds with the watchdog disabled stayed stalled for the full 5.77-second observation. The test covered nine profiles in each toolchain.

A separate Uno R3 simulation checked the address register at startup and after a watchdog reset for all 36 assigned addresses, 12 legacy slot values and five blank or invalid EEPROM cases. All 53 cases matched the expected address. Verify reset recovery and actual I²C transfers on the target board with its installed bootloader and fuse settings.

**Simulated benchmarks.** The repeating local diagnostic provides a short reference test. The long job shows sustained throughput. Each time is the worker’s `computeUs` value, excluding idle time, bus transfers and pool latency.

| Clock | Local test (nonce 1,000) | Simulated H/s | Long job (nonce 65,499) | Simulated H/s |
| --- | ---: | ---: | ---: | ---: |
| 16 MHz external | 240,784 µs | **4,157.3** | 15,490,012 µs | **4,228.4** |
| 8 MHz internal | 481,568 µs | **2,078.6** | 30,979,984 µs | **2,114.2** |

The supplied tests reported `Found` for all seven matching cases at both clocks. At the upper limit, a valid answer and an exhausted job can both contain 65,500 in the answer field. Read the status byte to distinguish `Found` (4) from `Exhausted` (5).

The master caches the worker identity. Reconnect the worker or restart the master after an update. The ESP8266 and ESP32 masters in release 1.0.0 estimate the number of attempts from the returned nonce. This worker can try candidates out of numerical order, so the displayed and submitted H/s can differ from the actual rate, especially on short jobs. The result format remains compatible with I²C protocol v1.

[Compare all workers](../README.md#program-flash-and-hashrate) · [Measure H/s on hardware](../README.md#measuring-hs-on-a-physical-worker)

## Engine Protocol and Source

The assembly entry point owns Timer0, Timer1 and the TWI interrupt. The ATmega328PB uses `TWI0_vect`. Other supported MCUs use `TWI_vect`. Keep the foreground dispatcher in the assembly runtime because its private register convention differs from the AVR-GCC C++ calling convention.

The master sends `BEGIN` (28 bytes), `TAIL` (24 bytes) and `START` (24 bytes). The worker validates frame lengths, CRC-8, command order, a matching nonzero job ID and a limit in the range 0–65,500. During loading, a status read returns `Loading` with the pending ID. The previous job can keep running. Only a complete, valid `START` replaces it.

An invalid transfer, bus error, stalled SCL (about 100 ms without progress) or a missing continuation discards the pending upload. The continuation timeout is approximately 1.05–1.31 s at 16 MHz and 1.05–1.57 s at 8 MHz. Retry from `BEGIN`. The previous job or its completed result remains available.

The 19-byte little-endian status packet is latched for each read. Bytes 10–13 contain `computeUs`, bytes 14–17 contain `idleMs` and byte 18 holds the CRC-8. Timer1 runs at `F_CPU / 64` with a software overflow counter. The worker counts 250 ticks per millisecond at 16 MHz or 125 at 8 MHz. The first job reports zero idle time.

**Recovery check on a bench bus.** Save the current result and its ID. Begin a new job and interrupt the upload before START. After two seconds the status should again report the original ID with a valid CRC. Repeat with a corrupted frame. A valid replacement must return its own ID without the previous answer or compute time. Confirm that the LED flashes only once for a complete result read, even if the master reads it again.

### GET_DEVICE_INFO (I²C v1 extension)

Write `05 1B` (opcode and CRC), send STOP or a repeated START, then read 13 bytes. CRC-8 uses polynomial `0x07`, MSB first, no reflection, initial value `0x00` and final XOR `0x00`. NACK the final byte and send STOP. The first read after the request returns identification. Subsequent reads return normal mining status. A new write cancels a pending selection.

| Bytes (zero-based) | Meaning |
| --- | --- |
| 0–2 | MCU signature (`1E 95 14` for ATmega328 / 328A, `1E 95 0F` for ATmega328P / 328PA or `1E 95 16` for ATmega328PB) |
| 3–6 | Configured `F_CPU` in Hz, unsigned 32-bit little-endian |
| 7–9 | Worker firmware major, minor and patch (`01 03 01`) |
| 10 | I²C protocol version (`01`) |
| 11 | Capabilities (`01` for identification support, bits 1–7 reserved) |
| 12 | CRC-8 over bytes 0–11 (poly `0x07`, init/xorout `0x00`) |

**Expected ATmega328P / 328PA replies.** Each example includes the CRC-8 calculated for firmware `1.3.1`. Other MCU signatures change the CRC.

| Clock | 13-byte response (hex) |
| --- | --- |
| 16 MHz | `1E 95 0F 00 24 F4 00 01 03 01 01 01 40` |
| 8 MHz | `1E 95 0F 00 12 7A 00 01 03 01 01 01 DF` |

### Source files

| File | Role |
| --- | --- |
| [ATmega328P_Worker_firmware.ino](ATmega328P_Worker_firmware.ino) | Arduino sketch wrapper and compile-time header checks |
| [Config.h](Config.h) | Slot selection, LED port bit and polarity, and watchdog switch (`WDT_EN`) |
| [Worker.h](Worker.h) | Firmware version (`1.3.1`) and `extern "C"` entry declarations |
| [duco_hash.h](duco_hash.h) | Shared workspace declaration. The assembly routines use a private calling convention. |
| [worker_twi.S](worker_twi.S) | Entry point, TWI interrupt handler, EEPROM addressing, Timer1, watchdog and LED |
| [duco_hash_mega328.S](duco_hash_mega328.S) | ATmega328 job processing engine |
| [Bus.h](Bus.h) | Command IDs, wire layout, slot mapping and CRC-8 definitions |
| [platformio.ini](platformio.ini) | Standalone project, default profile and source filter |
| [boards.ini](boards.ini) | Nine shared build profiles |

[ESP8266 master guide](../../Master_firmware/ESP8266_Master_firmware/README.md) · [ESP32 master guide](../../Master_firmware/ESP32_Master_firmware/README.md) · [Upstream Duino-Coin license](../../LICENSE-Duino-Coin.txt)
