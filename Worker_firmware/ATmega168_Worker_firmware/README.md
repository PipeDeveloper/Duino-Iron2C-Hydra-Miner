# ATmega168 / ATmega168P / ATmega168PA worker firmware

**Worker 1.1.0 · ESP8266 master 1.0.0 · Hydra I²C protocol v1**

ATmega168 uses a distinct build target. The P and PA markings share one target and one binary. Each chip runs one DUCO-S1A job at a time and returns the solution to its assigned slot on the master.

## Before compiling

- Open [ATmega168_Worker_firmware.ino](ATmega168_Worker_firmware.ino) in the `ATmega168_Worker_firmware/` directory. Keep the supplied C++ and header files together. Include [sha1_rounds.S](sha1_rounds.S) beside the sketch with the uppercase `.S` extension.
- Identify the chip marking, clock source and upload method. The oscillator, programmed fuses and build setting for `F_CPU` must agree. The worker uses the AVR core and the included hash engine.

## Wiring, address and first test

| Signal | AVR pin | ESP8266 master default |
| --- | --- | --- |
| SDA | PC4 / A4 (SDA) | GPIO4 |
| SCL | PC5 / A5 (SCL) | GPIO5 |
| Ground | GND | GND |

Use the GPIOs selected in **General Settings** if the master has been reconfigured. The default bus runs at 100 kHz. Check the supply levels and pull-ups against the [hardware guide](../../README.md#hardware).

### Worker addresses

Edit **[Config.h](Config.h)** in this worker's sketch folder **before compiling**. The default is the shared-image setting.

~~~cpp
#define WORKER_SLOT 0
~~~

| Setting | What to do |
| --- | --- |
| `0` · shared image | Upload the same firmware to every chip. Each worker uses its address from EEPROM. A blank worker listens at `0x30` until assigned. |
| `1`–`36` · fixed slot | Replace `0` with an unused slot number, rebuild and upload to the intended chip. For example, `#define WORKER_SLOT 15` sets W15 to `0x1E` at startup. Give each chip on the bus a different slot. |

W01–W32 use `0x10`–`0x2F`. W33–W36 use `0x31`–`0x34`. The master reserves `0x30` for assignment. The last two EEPROM bytes (`0x1FE`, `0x1FF`) store the address and its complement.

After uploading a **shared image**, connect only one unassigned worker at a time. On the **ESP8266 master's** serial monitor, select **115200 baud** and a **newline** terminator. If W15 is free, send each command after the preceding operation finishes.

~~~text
scan
assign 15
scan
~~~

The first scan should show `0x30 UNASSIGNED`. The second should show `0x1E worker`. Power-cycle the worker and scan once more to confirm the saved address. For a fixed-slot build, go directly to the verification scan.

### First test

1. On the master, open **Settings → Mining Settings → Workers**. Set **Worker count** to the highest assigned slot, enable the relevant slots and save.
2. Open **Dashboard → Workers**. Check the model (`ATmega168/168A` or `ATmega168P/PA`) and firmware **1.1.0**. The built-in LED flashes twice at startup. For an active-low LED, set `LED_ACTIVE_LOW` to `1` in [Config.h](Config.h) before uploading.
3. Select **Mining Settings → Mining → Operating mode → Local diagnostics** and save. This setting applies to the whole rig. The master runs a nonce-50 warm-up and then repeats nonce 1000. Look for `W15 OK nonce=1000` on the master's serial monitor when using the example slot.
4. Return to **Mine in pool** and save to resume pool jobs. A single worker LED flash marks the master's first complete I²C read of a solved job. The master's **Console** reports the subsequent pool verdict.

## Arduino IDE

1. In Arduino IDE 2, add the [MiniCore package index](https://mcudude.github.io/MiniCore/package_MCUdude_MiniCore_index.json) in **Preferences → Additional Boards Manager URLs**, then install **MiniCore 3.1.3** in **Boards Manager**.
2. Select **MiniCore → ATmega168**, then match **Tools → Variant** to the marking on the chip.

   | Chip marking | MiniCore variant | PlatformIO environment |
   | --- | --- | --- |
   | ATmega168 | 168 / 168A | `worker168` |
   | ATmega168P or ATmega168PA | 168P / 168PA | `worker168p` |

3. With MiniCore, select the physical clock, **LTO enabled** and **EEPROM retained**. For an existing compatible UART0 bootloader select **Yes (UART0)**. For ISP use **No bootloader**.
4. Click **Verify**. For serial upload, select the port and click **Upload**. For ISP, select your programmer and use **Sketch → Upload Using Programmer**.

For a new chip or an intentional fuse change, **Tools → Burn Bootloader** applies the selected MiniCore fuse settings through ISP, including when **No bootloader** is selected. Chip erase can clear the stored address depending on the existing EESAVE fuse. Verify the slot after programming.

## Arduino CLI

Run the commands from this sketch directory using Arduino CLI 1.6.0. For MiniCore, configure the board index once and install the core.

~~~sh
arduino-cli config add board_manager.additional_urls https://mcudude.github.io/MiniCore/package_MCUdude_MiniCore_index.json
arduino-cli core update-index
arduino-cli core install MiniCore:avr@3.1.3
~~~

**ATmega168, external 16 MHz with UART0.** Replace `COM6` with the serial adapter port.

~~~sh
arduino-cli compile --fqbn MiniCore:avr:168:variant=modelNonP,clock=16MHz_external,bootloader=uart0,LTO=Os_flto --output-dir build/modelNonP .
arduino-cli upload --fqbn MiniCore:avr:168:variant=modelNonP,clock=16MHz_external,bootloader=uart0,LTO=Os_flto --port COM6 --input-dir build/modelNonP .
~~~

**ATmega168P or ATmega168PA, external 16 MHz with UART0.**

~~~sh
arduino-cli compile --fqbn MiniCore:avr:168:variant=modelP,clock=16MHz_external,bootloader=uart0,LTO=Os_flto --output-dir build/modelP .
arduino-cli upload --fqbn MiniCore:avr:168:variant=modelP,clock=16MHz_external,bootloader=uart0,LTO=Os_flto --port COM6 --input-dir build/modelP .
~~~

For USBasp, set `bootloader=no_bootloader` in both commands and replace `--port COM6` with `--programmer usbasp` in the upload command.

## PlatformIO

Open the repository root or this sketch directory in PlatformIO. In **Project Tasks**, select the environment for your chip and use **General → Build** or **Upload**. The [module configuration](platformio.ini) uses `platformio/atmelavr@5.1.0`, a 16 MHz CPU clock and USBasp. If the board uses a different clock, set `board_build.f_cpu` to the actual frequency. Programming the fuses is a separate operation.

**ATmega168**

~~~sh
pio run -e worker168
pio run -e worker168 -t upload
~~~

**ATmega168P / ATmega168PA**

~~~sh
pio run -e worker168p
pio run -e worker168p -t upload
~~~

## Performance

| Build target | Program flash | Global SRAM | Median time for nonce 1000 | Hashrate |
| --- | ---: | ---: | ---: | ---: |
| ATmega168P 1.1.0 | 14,358 B | 392 B | 0.517104 s | **1,935.8 H/s** |

The figures use MiniCore 3.1.3, AVR-GCC 7.3.0, external 16 MHz, LTO enabled and no bootloader. The full firmware ran in simavr. The median covers three jobs after warm-up. A nonce of 1000 takes 1,001 attempts including nonce zero. H/s uses the AVR's compute time and excludes pool and network latency.

Both MiniCore variants have the same flash and SRAM footprint. With the UART0 bootloader, 14,358 of the 16,000 available program bytes are occupied, leaving 1,642 bytes. The timing shown is for the ATmega168P build. Select the non-P target when programming an ATmega168, even though the measured sizes match.

[Compare all workers](../README.md#program-flash-and-hashrate) · [Measure H/s on hardware](../README.md#measuring-hs-on-a-physical-worker)

## Engine Protocol and Source

The ATmega168 family caches the fixed prefix and reuses a 64-byte circular buffer for the SHA-1 schedule. The assembly routine keeps the working words in AVR registers through rounds 10–75. C++ checks the round-76 filter, completes the remaining rounds for candidates that pass and compares the full digest.

The master sends a job in three frames of 28, 24 and 24 bytes. A normal status read returns 19 bytes, including the job ID. The TWI interrupt handler serves status and identification requests while the main loop searches.

### GET_DEVICE_INFO (I²C v1 extension)

Write `05 1B` (opcode and CRC), send STOP, then read 13 bytes. NACK the final byte and send STOP. The first read after the request returns identification. Subsequent reads return normal mining status. A new write cancels a pending selection.

| Bytes (zero-based) | Meaning |
| --- | --- |
| 0–2 | MCU signature from the selected AVR device header, in `SIGNATURE_0`, `SIGNATURE_1`, `SIGNATURE_2` order |
| 3–6 | Configured `F_CPU` in Hz, unsigned 32-bit little-endian |
| 7–9 | Worker firmware major, minor and patch |
| 10 | I²C protocol version (`01`) |
| 11 | Capabilities (`01` for identification support, bits 1–7 reserved) |
| 12 | CRC-8 over bytes 0–11 |

ATmega168 reports `1E 94 06`. ATmega168P and ATmega168PA report `1E 94 0B`. The request and response use CRC-8 polynomial `0x07`, initial value `0x00`, MSB first, no reflection and final XOR `0x00`. The request CRC covers the opcode.

### Source files

| File | Role |
| --- | --- |
| [Config.h](Config.h) | Slot selection and LED polarity |
| [Worker.cpp](Worker.cpp) | TWI handler, EEPROM addressing, jobs and LED events |
| [Bus.h](Bus.h) | Command IDs, wire layout, slot mapping and CRC-8 |
| [duco_hash.cpp](duco_hash.cpp) | Job preparation and candidate verification |
| [sha1_rounds.S](sha1_rounds.S) | SHA-1 compression rounds 10–75 |

[ESP8266 master guide](../../Master_firmware/ESP8266_Master_firmware/README.md) · [Upstream Duino-Coin license](../../LICENSE-Duino-Coin.txt)
