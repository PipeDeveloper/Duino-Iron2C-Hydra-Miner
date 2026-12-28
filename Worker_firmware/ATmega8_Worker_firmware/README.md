# ATmega8 / ATmega8A worker firmware

**Worker 1.2.0 · ESP8266 and ESP32 masters · Hydra I²C protocol v1**

The same sketch supports the ATmega8 and ATmega8A with a **16 MHz external crystal** or the **8 MHz internal RC oscillator**. Each chip occupies one worker slot on the I²C bus.

## Before compiling

- Extract [ATmega8_Worker_firmware.ino](ATmega8_Worker_firmware.ino) and its folder into a **clean directory**. Keep both uppercase `.S` files and all headers together. If upgrading in place from 1.1.0, remove `Worker.cpp` and `duco_hash.cpp` first. They define symbols that the assembly files now provide.
- Check the oscillator, supply voltage and fuse settings for the installed chip. The firmware accepts only `F_CPU = 16000000` or `8000000`. A clock mismatch affects the reported frequency, elapsed time and H/s.
- Edit [Config.h](Config.h) before building. The defaults are `WORKER_SLOT 0`, `LED_PIN 5` (Arduino D13), `LED_ACTIVE_LOW 0` and `WDT_EN 1`. The watchdog is enabled with a nominal timeout of about 2 seconds. Check that any third-party bootloader handles watchdog resets.

## Wiring, address and first test

| Signal | Arduino / MiniCore | ATmega8 port | ESP8266 master default | ESP32 DevKit V1 default |
| --- | --- | --- | --- | --- |
| SDA | A4 | PC4 | GPIO4 | GPIO21 |
| SCL | A5 | PC5 | GPIO5 | GPIO22 |
| Status LED | D13 (`LED_BUILTIN`) | PB5 / SCK | — | — |
| Ground | GND | GND | GND | GND |

**Keep `LED_PIN 5` for D13.** The assembly driver selects a bit in `PORTB`. Bit 5 corresponds to D13 in MiniCore. On a custom PCB, check the [ATmega8A pin diagrams](https://www.microchip.com/content/dam/mchp/documents/OTH/ProductDocuments/DataSheets/Microchip8bitmcuAVRATmega8Adatasheetsummary40001991A.pdf#page=9). The LED signal is on physical pin 19 in PDIP-28 and pin 17 in TQFP-32. SDA and SCL use pins 27 and 28 in both packages. On PDIP-28, connect both ground pins (8 and 22).

If you changed the master's pins in **General Settings**, use the selected GPIOs. Start at **100 kHz**. Connect both grounds and power both VCC and AVCC on the AVR. For a 5 V worker and a 3.3 V master, use a bidirectional I²C level shifter with pull-ups on each side to the corresponding logic supply. Keep 5 V off the ESP pins. See [Hardware](../../README.md#hardware).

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
2. Open **Dashboard → Workers**. Check the model (`ATmega8/8A`) and firmware **1.2.0**. The status LED on D13 flashes twice at startup (`100 ms` ON / `150 ms` OFF). For an active-low LED, set `LED_ACTIVE_LOW` to `1` in [Config.h](Config.h) before uploading.
3. Select **Mining Settings → Mining → Operating mode → Local diagnostics** and save. This setting applies to the whole rig. The master runs a nonce-50 warm-up and then repeats nonce 1000. Look for `W01 OK nonce=1000` on the master's serial monitor when using the example slot.
4. Return to **Mine in pool** and save to resume pool jobs. A single worker LED flash marks the master's first complete I²C read of a solved job. Check the master's **Console** for pool acceptance.

## Arduino IDE

1. In Arduino IDE 2, add the [MiniCore package index](https://mcudude.github.io/MiniCore/package_MCUdude_MiniCore_index.json) in **Preferences → Additional Boards Manager URLs**, then install **MiniCore 3.1.3** in **Boards Manager**.
2. Select **MiniCore → ATmega8** for both `ATmega8` and `ATmega8A` chip markings.
3. Select the physical clock (**External 16 MHz** or **Internal 8 MHz**), **LTO enabled** and **EEPROM retained**. Choose **Yes (UART0)** for an existing compatible serial bootloader or **No bootloader** for ISP.
4. Click **Verify** and check the actual sketch size against **7,808 B** for UART0 or **8,192 B** for ISP. The [recorded UART0 build](#performance) left only 44 bytes free. If the sketch exceeds 7,808 B, use the ISP configuration and program the matching fuses before uploading.
5. For serial upload, select the port and click **Upload**. For ISP, select your programmer and use **Sketch → Upload Using Programmer**.

For a new chip or an intentional fuse change, **Tools → Burn Bootloader** applies the selected MiniCore fuse settings through ISP, including when **No bootloader** is selected. A chip erase can clear the saved address depending on the existing EESAVE fuse. Verify the slot after programming.

## Arduino CLI

Run these commands from the sketch directory. Add the board index once and install the same MiniCore version as in Arduino IDE.

~~~sh
arduino-cli config add board_manager.additional_urls https://mcudude.github.io/MiniCore/package_MCUdude_MiniCore_index.json
arduino-cli core update-index
arduino-cli core install MiniCore:avr@3.1.3
~~~

**External 16 MHz with UART0.** Replace `COM6` with the serial adapter port. Upload only after checking that the sketch fits.

~~~sh
arduino-cli compile --fqbn MiniCore:avr:8:clock=16MHz_external,bootloader=uart0,eeprom=keep,LTO=Os_flto --output-dir build/uart .
arduino-cli upload --fqbn MiniCore:avr:8:clock=16MHz_external,bootloader=uart0,eeprom=keep,LTO=Os_flto --port COM6 --input-dir build/uart .
~~~

**Internal 8 MHz with USBasp.** This example assumes the fuses already select the internal 8 MHz oscillator.

~~~sh
arduino-cli compile --fqbn MiniCore:avr:8:clock=8MHz_internal,bootloader=no_bootloader,eeprom=keep,LTO=Os_flto --output-dir build/isp .
arduino-cli upload --fqbn MiniCore:avr:8:clock=8MHz_internal,bootloader=no_bootloader,eeprom=keep,LTO=Os_flto --programmer usbasp --input-dir build/isp .
~~~

For external 16 MHz over ISP, use `clock=16MHz_external` in both ISP commands. An empty `.eep` file is expected because the worker writes its address at runtime.

## PlatformIO

Open the [repository root](../../platformio.ini) or the [worker folder](platformio.ini). Both use [boards.ini](boards.ini) with `platformio/atmelavr@5.1.0`, MiniCore, LTO and USBasp. In **Project Tasks**, choose the environment matching your hardware, then **General → Build** or **Upload**.

| Environment | Clock | Selection |
| --- | --- | --- |
| `worker_atmega8_16` | 16 MHz external | Default in this worker folder |
| `worker` | 16 MHz external | Alias for existing scripts and CI |
| `worker_atmega8_8` | 8 MHz internal | Select explicitly |

From the root, always select a worker environment. The root default is the `wemos_d1_mini` master. Use one pair of commands for the installed clock.

~~~sh
# External 16 MHz
pio run -e worker_atmega8_16
pio run -e worker_atmega8_16 -t upload

# Internal 8 MHz
pio run -e worker_atmega8_8
pio run -e worker_atmega8_8 -t upload
~~~

The build sets `F_CPU`. Configure the oscillator and fuses separately. Both projects select only `worker_twi.S` and `duco_hash_mega8.S` for this target. The worker supplies its own `main()` and interrupt handlers.

## Performance

**Hardware.** The original 1.2.0 worker reported **3,349.1–3,350.3 H/s** on an ATmega8. The hardware clock was not recorded. This is the observed range before the TWI and timing corrections. The mining engine is unchanged.

**Simulation.** The following results also precede the corrections. A job ending at nonce 1000 includes 1,001 attempts, starting at zero. The reported rate excludes network and pool delays.

| Worker | Clock | Cycles per hash | Median compute time | Simulated H/s | Reported to master |
| --- | --- | ---: | ---: | ---: | ---: |
| 1.2.0 | 16 MHz external | 4,812.5 | 0.3011 s | **3,324.7** | 3,324.7 |
| 1.2.0 | 8 MHz internal | 4,839.2 | 0.6055 s | **1,653.2** | 1,653.2 |
| 1.1.0 reference | 16 MHz external | — | 1.152152 s | **868.8** | — |

**Arduino IDE build after the corrections.** The UART0 build used **7,764 of 7,808 B** of program flash (99%) and **400 of 1,024 B** of global SRAM (39%). This leaves **44 B** for program growth and **624 B** for the stack, local variables and interrupt handlers. Verify the size again if you change the toolchain or build settings.

This build report covers memory use. The hardware rate and the simulation results above were recorded before the timing and I²C changes.

[Compare all workers](../README.md#program-flash-and-hashrate) · [Measure H/s on hardware](../README.md#measuring-hs-on-a-physical-worker)

## Engine Protocol and Source

The master sends `BEGIN` (28 bytes), `TAIL` (24 bytes) and `START` (24 bytes). The TWI interrupt handler receives these frames and serves status and identification requests. The worker rejects job ID zero. A bus error, a failed CRC or an SCL timeout during loading discards the incomplete transfer. The timeout is approximately 100 ms with SCL low and no TWI progress. Restart with `BEGIN`. Recovery keeps a ready job, a running job or a completed result available.

The normal 19-byte status packet uses little-endian integers. Bytes 10–13 contain `computeUs` and bytes 14–17 contain `idleMs`. Byte 18 is the CRC-8. Timer0 runs at `F_CPU / 64`. The worker counts 250 ticks per millisecond at 16 MHz or 125 at 8 MHz, rounding down to whole milliseconds. The first job reports zero idle time. Intervals must be shorter than one full 32-bit timer period, about 4 h 46 min at 16 MHz or 9 h 33 min at 8 MHz.

### GET_DEVICE_INFO (I²C v1 extension)

Write `05 1B` (opcode and CRC), send STOP or a repeated START, then read 13 bytes. CRC-8 uses polynomial `0x07`, MSB first, no reflection, initial value `0x00` and final XOR `0x00`. NACK the final byte and send STOP. The first read after the request returns identification. Subsequent reads return normal mining status. A new write cancels a pending selection.

| Bytes (zero-based) | Meaning |
| --- | --- |
| 0–2 | MCU signature (`1E 93 07` for ATmega8 / ATmega8A) |
| 3–6 | Configured `F_CPU` in Hz, unsigned 32-bit little-endian |
| 7–9 | Worker firmware major, minor and patch (`01 02 00`) |
| 10 | I²C protocol version (`01`) |
| 11 | Capabilities (`01` for identification support, bits 1–7 reserved) |
| 12 | CRC-8 over bytes 0–11 (poly `0x07`, init/xorout `0x00`) |

**16 MHz identification reply**

~~~text
1E 93 07  00 24 F4 00  01 02 00  01  01  36
~~~

**8 MHz identification reply**

~~~text
1E 93 07  00 12 7A 00  01 02 00  01  01  A9
~~~

### Source files

| File | Role |
| --- | --- |
| [ATmega8_Worker_firmware.ino](ATmega8_Worker_firmware.ino) | Sketch entry point calling `initWorker` and `serviceWorker` |
| [Config.h](Config.h) | Slot selection, LED port bit and polarity, and watchdog switch (`WDT_EN`) |
| [Worker.h](Worker.h) | Firmware version (`1.2.0`) and `extern "C"` entry declarations |
| [duco_hash.h](duco_hash.h) | Shared workspace declarations for the `avr4` SHA-1 engine |
| [worker_twi.S](worker_twi.S) | Entry point, TWI interrupt handler, EEPROM addressing, Timer0, watchdog and LED |
| [duco_hash_mega8.S](duco_hash_mega8.S) | ATmega8 job processing engine |
| [Bus.h](Bus.h) | Command IDs, wire layout, slot mapping and CRC-8 definitions |
| [platformio.ini](platformio.ini) | Standalone project, default profile and source filter |
| [boards.ini](boards.ini) | Shared 16 MHz and 8 MHz profiles and the `worker` alias |

[ESP8266 master guide](../../Master_firmware/ESP8266_Master_firmware/README.md) · [ESP32 master guide](../../Master_firmware/ESP32_Master_firmware/README.md) · [Upstream Duino-Coin license](../../LICENSE-Duino-Coin.txt)
