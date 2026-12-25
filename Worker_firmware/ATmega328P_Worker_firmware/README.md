# ATmega328P worker firmware

**Worker 1.3.0 · ESP8266 and ESP32 masters · Hydra I²C protocol v1**

The guide covers custom MiniCore boards and Arduino Uno R3 boards fitted with an ATmega328P. Each chip runs one DUCO-S1A job at a time and returns the solution to its assigned slot on the master.

## Before compiling

- Open [ATmega328P_Worker_firmware.ino](ATmega328P_Worker_firmware.ino) in the `ATmega328P_Worker_firmware/` directory. Keep the supplied C++ and header files together. Include [sha1_delta.S](sha1_delta.S) and [sha1_rounds.S](sha1_rounds.S) beside the sketch with the uppercase `.S` extension.
- Identify the chip marking, clock source and upload method. The oscillator, programmed fuses and build setting for `F_CPU` must agree. The worker uses the AVR core and the included hash engine.

## Wiring, address and first test

| Signal | AVR pin | ESP8266 D1 mini default | ESP32 DevKit V1 default |
| --- | --- | --- | --- |
| SDA | PC4 / A4 (Uno SDA) | GPIO4 | GPIO21 |
| SCL | PC5 / A5 (Uno SCL) | GPIO5 | GPIO22 |
| Ground | GND | GND | GND |

Use the GPIOs selected in **General Settings** if the master has been reconfigured. The default bus runs at 100 kHz. Check the supply levels and pull-ups against the [hardware guide](../../README.md#hardware).

### Worker addresses

Edit **[Config.h](Config.h)** in this worker's sketch folder **before compiling**. The default is the shared-image setting.

~~~cpp
#define WORKER_SLOT 0
~~~

| Setting | What to do |
| --- | --- |
| `0` · shared image | Upload the same firmware to every chip. Each worker uses its address from EEPROM. A blank worker listens at `0x30` until assigned. |
| `1`–`36` · fixed slot | Replace `0` with an unused slot number, rebuild and upload to the intended chip. For example, `#define WORKER_SLOT 13` sets W13 to `0x1C` at startup. Give each chip on the bus a different slot. |

W01–W32 use `0x10`–`0x2F`. W33–W36 use `0x31`–`0x34`. The master reserves `0x30` for assignment. The last two EEPROM bytes (`0x3FE`, `0x3FF`) store the address and its complement.

After uploading a **shared image**, connect only one unassigned worker at a time. On the **master's** serial monitor, select **115200 baud** and a **newline** terminator. If W13 is free, send each command after the preceding operation finishes.

~~~text
scan
assign 13
scan
~~~

The first scan should show `0x30 UNASSIGNED`. The second should show `0x1C worker`. Power-cycle the worker and scan once more to confirm the saved address. For a fixed-slot build, go directly to the verification scan.

### First test

1. On the master, open **Settings → Mining Settings → Workers**. Set **Worker count** to the highest assigned slot, enable the relevant slots and save.
2. Open **Dashboard → Workers**. Check the model (`ATmega328P`) and firmware **1.3.0**. The built-in LED flashes twice at startup. For an active-low LED, set `LED_ACTIVE_LOW` to `1` in [Config.h](Config.h) before uploading.
3. Select **Mining Settings → Mining → Operating mode → Local diagnostics** and save. This setting applies to the whole rig. The master runs a nonce-50 warm-up and then repeats nonce 1000. Look for `W13 OK nonce=1000` on the master's serial monitor when using the example slot.
4. Return to **Mine in pool** and save to resume pool jobs. A single worker LED flash marks the master's first complete I²C read of a solved job. The master's **Console** reports the subsequent pool verdict.

## Arduino IDE

1. In Arduino IDE 2, add the [MiniCore package index](https://mcudude.github.io/MiniCore/package_MCUdude_MiniCore_index.json) in **Preferences → Additional Boards Manager URLs**, then install **MiniCore 3.1.3** in **Boards Manager** for a custom PCB. For a factory Uno R3, use the Arduino AVR Boards package in step 2.
2. For a custom PCB select **MiniCore → ATmega328 → Variant → 328P / 328PA**. For an Uno R3 with its factory bootloader, install **Arduino AVR Boards 1.8.6** and select **Arduino Uno**.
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

**Custom PCB, external 16 MHz with USBasp.**

~~~sh
arduino-cli compile --fqbn MiniCore:avr:328:variant=modelP,clock=16MHz_external,bootloader=no_bootloader,LTO=Os_flto --output-dir build/isp .
arduino-cli upload --fqbn MiniCore:avr:328:variant=modelP,clock=16MHz_external,bootloader=no_bootloader,LTO=Os_flto --programmer usbasp --input-dir build/isp .
~~~

**Uno R3 with its factory bootloader.** Use Arduino AVR Boards for this profile. Replace `COM6` with the USB serial port.

~~~sh
arduino-cli core update-index
arduino-cli core install arduino:avr@1.8.6
~~~

~~~sh
arduino-cli compile --fqbn arduino:avr:uno --output-dir build/uno .
arduino-cli upload --fqbn arduino:avr:uno --port COM6 --input-dir build/uno .
~~~

## PlatformIO

Use [worker328p](boards.ini) for a custom 16 MHz ATmega328P with USBasp. Open either the repository root or the worker directory, then select **Project Tasks → worker328p → General → Build**. Use **Upload** to program the board. The configured clock must match the physical oscillator and fuses.

~~~sh
pio run -e worker328p
pio run -e worker328p -t upload
~~~

For an Uno R3 with its factory bootloader, open the [worker directory](platformio.ini) directly and select `worker_uno`. Replace `COM6` with your serial port.

~~~sh
pio run -e worker_uno
pio run -e worker_uno -t upload --upload-port COM6
~~~

## Performance

The reported ATmega328P hardware result for **v1.3.0** is **3,860 H/s**. This revision improves the algorithm implementation and tunes the AVR assembly for the ATmega328P architecture. The measured rate is a reference for the tested board. The maximum rate of the chip has not been established.

| Resource | Used | Available | Remaining | Arduino IDE usage |
| --- | ---: | ---: | ---: | ---: |
| Program flash | 29,330 B | 30,720 B | 1,390 B | 95% |
| Global SRAM | 686 B | 2,048 B | 1,362 B | 33% |

The Arduino IDE build summary reports 30,720 bytes available to the sketch. This limit varies with the board profile and bootloader. The remaining SRAM is shared by the stack, local variables and other runtime allocations.

[Compare all workers](../README.md#program-flash-and-hashrate) · [Measure H/s on hardware](../README.md#measuring-hs-on-a-physical-worker)

## Engine Protocol and Source

The worker exposes its firmware version through `GET_DEVICE_INFO`. Version 1.3.0 uses the existing Hydra I²C v1 frame format.

The master sends a job in three frames of 28, 24 and 24 bytes. A normal status read returns 19 bytes, including the job ID. The TWI interrupt handler serves status and identification requests while the main loop searches.

### GET_DEVICE_INFO (I²C v1 extension)

Write `05 1B` (opcode and CRC), send STOP, then read 13 bytes. NACK the final byte and send STOP. The first read after the request returns identification. Subsequent reads return normal mining status. A new write cancels a pending selection.

| Bytes (zero-based) | Meaning |
| --- | --- |
| 0–2 | MCU signature from the selected AVR device header, in `SIGNATURE_0`, `SIGNATURE_1`, `SIGNATURE_2` order |
| 3–6 | Configured `F_CPU` in Hz, unsigned 32-bit little-endian |
| 7–9 | Worker firmware major, minor and patch (`01 03 00` for 1.3.0) |
| 10 | I²C protocol version (`01`) |
| 11 | Capabilities (`01` for identification support, bits 1–7 reserved) |
| 12 | CRC-8 over bytes 0–11 |

ATmega328P reports `1E 95 0F`. The request and response use CRC-8 polynomial `0x07`, initial value `0x00`, MSB first, no reflection and final XOR `0x00`. The request CRC covers the opcode.

### Source files

| File | Role |
| --- | --- |
| [Config.h](Config.h) | Slot selection and LED polarity |
| [Worker.h](Worker.h) | Firmware version reported to the master |
| [Worker.cpp](Worker.cpp) | TWI handler, EEPROM addressing, jobs and LED events |
| [Bus.h](Bus.h) | Command IDs, wire layout, slot mapping and CRC-8 |
| [duco_hash.cpp](duco_hash.cpp) | Job preparation and candidate verification |
| [sha1_delta.S](sha1_delta.S) | Flash-resident schedule updates for decimal digits |
| [sha1_rounds.S](sha1_rounds.S) | AVR SHA-1 compression rounds |

[ESP8266 master guide](../../Master_firmware/ESP8266_Master_firmware/README.md) · [ESP32 master guide](../../Master_firmware/ESP32_Master_firmware/README.md) · [Upstream Duino-Coin license](../../LICENSE-Duino-Coin.txt)
