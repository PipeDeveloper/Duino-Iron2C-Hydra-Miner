# ATmega8 / ATmega8A worker firmware

**Worker 1.1.0 · ESP8266 master 1.0.0 · Hydra I²C protocol v1**

The two CLI examples cover an external 16 MHz clock with UART and an internal 8 MHz clock with ISP. Each chip runs one DUCO-S1A job at a time and returns the solution to its assigned slot on the master.

## Before compiling

- Open [ATmega8_Worker_firmware.ino](ATmega8_Worker_firmware.ino) in the `ATmega8_Worker_firmware/` directory. Keep the supplied C++ and header files together.
- Identify the chip marking, clock source and upload method. The oscillator, programmed fuses and build setting for `F_CPU` must agree. The worker uses the AVR core and the included hash engine.

## Wiring, address and first test

| Signal | AVR pin | ESP8266 master default |
| --- | --- | --- |
| SDA | PC4 / SDA | GPIO4 |
| SCL | PC5 / SCL | GPIO5 |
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
| `1`–`36` · fixed slot | Replace `0` with an unused slot number, rebuild and upload to the intended chip. For example, `#define WORKER_SLOT 1` sets W01 to `0x10` at startup. Give each chip on the bus a different slot. |

W01–W32 use `0x10`–`0x2F`. W33–W36 use `0x31`–`0x34`. The master reserves `0x30` for assignment. The last two EEPROM bytes (`0x1FE`, `0x1FF`) store the address and its complement.

After uploading a **shared image**, connect only one unassigned worker at a time. On the **ESP8266 master's** serial monitor, select **115200 baud** and a **newline** terminator. If W01 is free, send each command after the preceding operation finishes.

~~~text
scan
assign 1
scan
~~~

The first scan should show `0x30 UNASSIGNED`. The second should show `0x10 worker`. Power-cycle the worker and scan once more to confirm the saved address. For a fixed-slot build, go directly to the verification scan.

### First test

1. On the master, open **Settings → Mining Settings → Workers**. Set **Worker count** to the highest assigned slot, enable the relevant slots and save.
2. Open **Dashboard → Workers**. Check the model (`ATmega8/8A`) and firmware **1.1.0**. The built-in LED flashes twice at startup. For an active-low LED, set `LED_ACTIVE_LOW` to `1` in [Config.h](Config.h) before uploading.
3. Select **Mining Settings → Mining → Operating mode → Local diagnostics** and save. This setting applies to the whole rig. The master runs a nonce-50 warm-up and then repeats nonce 1000. Look for `W01 OK nonce=1000` on the master's serial monitor when using the example slot.
4. Return to **Mine in pool** and save to resume pool jobs. A single worker LED flash marks the master's first complete I²C read of a solved job. The master's **Console** reports the subsequent pool verdict.

## Arduino IDE

1. In Arduino IDE 2, add the [MiniCore package index](https://mcudude.github.io/MiniCore/package_MCUdude_MiniCore_index.json) in **Preferences → Additional Boards Manager URLs**, then install **MiniCore 3.1.3** in **Boards Manager**.
2. Select **MiniCore → ATmega8** for both chip markings.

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

**External 16 MHz with UART0.** Replace `COM6` with the serial adapter port.

~~~sh
arduino-cli compile --fqbn MiniCore:avr:8:clock=16MHz_external,bootloader=uart0,eeprom=keep,LTO=Os_flto --output-dir build/uart .
arduino-cli upload --fqbn MiniCore:avr:8:clock=16MHz_external,bootloader=uart0,eeprom=keep,LTO=Os_flto --port COM6 --input-dir build/uart .
~~~

**Internal 8 MHz with USBasp.** This example assumes the fuses already select the internal 8 MHz oscillator.

~~~sh
arduino-cli compile --fqbn MiniCore:avr:8:clock=8MHz_internal,bootloader=no_bootloader,eeprom=keep,LTO=Os_flto --output-dir build/isp .
arduino-cli upload --fqbn MiniCore:avr:8:clock=8MHz_internal,bootloader=no_bootloader,eeprom=keep,LTO=Os_flto --programmer usbasp --input-dir build/isp .
~~~

The worker writes its address at runtime. An empty `.eep` output is expected when the sketch contains no EEPROM initializer. Use the startup flashes and `scan` to check the installed sketch.

## PlatformIO

Open the repository root or this sketch directory in PlatformIO. In **Project Tasks**, select the environment for your chip and use **General → Build** or **Upload**. The [module configuration](platformio.ini) uses `platformio/atmelavr@5.1.0`, a 16 MHz CPU clock and USBasp. If the board uses a different clock, set `board_build.f_cpu` to the actual frequency. Programming the fuses is a separate operation.

~~~sh
pio run -e worker
pio run -e worker -t upload
~~~

## Performance

| Build target | Program flash | Global SRAM | Median time for nonce 1000 | Hashrate |
| --- | ---: | ---: | ---: | ---: |
| ATmega8 1.1.0 | 6,264 B | 392 B | 1.152152 s | **868.8 H/s** |

The figures use MiniCore 3.1.3, AVR-GCC 7.3.0, external 16 MHz, LTO enabled and no bootloader. The full firmware ran in simavr. The median covers three jobs after warm-up. A nonce of 1000 takes 1,001 attempts including nonce zero. H/s uses the AVR's compute time and excludes pool and network latency.

The 16 MHz MiniCore UART0 profile also uses 6,264 bytes. Its 7,808-byte sketch limit leaves 1,544 bytes available.

[Compare all workers](../README.md#program-flash-and-hashrate) · [Measure H/s on hardware](../README.md#measuring-hs-on-a-physical-worker)

## Engine Protocol and Source

The ATmega8 caches the SHA-1 state after the ten rounds shared by every nonce in the job. A 16-word circular buffer holds the message schedule. A filter after round 76 discards candidates early. Candidates that pass must match all 160 digest bits. The C++ implementation and inline AVR rotations fit in the 8 KiB device.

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

ATmega8 and ATmega8A report `1E 93 07`. The request and response use CRC-8 polynomial `0x07`, initial value `0x00`, MSB first, no reflection and final XOR `0x00`. The request CRC covers the opcode.

At 16 MHz, an ATmega8 running worker 1.1.0 returns the following 13 bytes.

~~~text
1E 93 07  00 24 F4 00  01 01 00  01  01  0C
~~~

### Source files

| File | Role |
| --- | --- |
| [Config.h](Config.h) | Slot selection and LED polarity |
| [Worker.cpp](Worker.cpp) | TWI handler, EEPROM addressing, jobs and LED events |
| [Bus.h](Bus.h) | Command IDs, wire layout, slot mapping and CRC-8 |
| [duco_hash.cpp](duco_hash.cpp) | Job preparation and candidate verification |

[ESP8266 master guide](../../Master_firmware/ESP8266_Master_firmware/README.md) · [Upstream Duino-Coin license](../../LICENSE-Duino-Coin.txt)
