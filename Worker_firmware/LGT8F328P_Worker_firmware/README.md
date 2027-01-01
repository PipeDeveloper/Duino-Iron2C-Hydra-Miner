# LGT8F328P worker firmware

**Worker 1.1.0 · ESP8266 and ESP32 masters · Hydra I²C protocol v1**

Use the **32 MHz** profile for an LGT8F328P MiniEVB or a compatible 32-pin board. The **16 MHz** profile uses the same internal oscillator with a divider of two. Both profiles use the same sketch and slot map.

## Before compiling

- Extract [LGT8F328P_Worker_firmware.ino](LGT8F328P_Worker_firmware.ino) and its companion files into a clean folder of the same name. Older engine sources left in the sketch directory can cause duplicate symbols.
- Install **LGT8fx Boards 3.4.0**. Choose **LGT8F328 → 328P-LQFP32**, including on Nano-style boards. Keep **1 KB E2PROM** and match the upload speed to the installed bootloader. The examples use **57600 baud**.
- Check [Config.h](Config.h) before upload. The defaults select slot 0, D13 (`LED_PIN 5`, bit 5 of Port B) and an active-high LED. Set `LED_ACTIVE_LOW` to `1` for an active-low LED.
- The hardware profiles enable a nominal **four-second watchdog** using the LGT 32 kHz watchdog clock. For a bootloader that cannot recover from a watchdog reset, uncomment `#define WDT_EN 0` in [Config.h](Config.h) before upload. Test a restart and a power cycle on one board before deploying a batch.

## Wiring, address and first test

| Signal | LGT8F328P MiniEVB | ESP8266 D1 mini default | ESP32 DevKit V1 default |
| --- | --- | --- | --- |
| SDA | A4 / PC4 | GPIO4 | GPIO21 |
| SCL | A5 / PC5 | GPIO5 | GPIO22 |
| Status LED | D13 / PB5 (SCK) | — | — |
| Ground | GND | GND | GND |

Check the pins in the master's **General Settings**. Start at **100 kHz**. The worker disables its internal SDA and SCL pull-ups. For a 5 V worker and a 3.3 V master, use a bidirectional I²C level shifter, pull-ups to the respective supply on each side and a common ground. See [Hardware](../../README.md#hardware).

### Worker addresses

Edit **[Config.h](Config.h)** before compiling. The default lets multiple boards use one image.

~~~cpp
#define WORKER_SLOT 0
~~~

| Setting | Startup behavior |
| --- | --- |
| `0` · shared image | Load a valid saved address. Otherwise import a legacy slot from 1 through 12 at byte 0, if present. A blank board listens at `0x30`. |
| `1`–`36` · fixed slot | Store and verify that slot at startup. For example, `#define WORKER_SLOT 1` selects W01 at `0x10`. Use a different number for each chip. |

W01–W32 use `0x10`–`0x2F`. W33–W36 use `0x31`–`0x34`. Address `0x30` is reserved for commissioning.

The worker stores the address and its bitwise complement at `EEPROM.length() - 2` and `EEPROM.length() - 1`. The 1 KB LGT8fx layout exposes 1,020 logical bytes, so the pair occupies `0x3FA` and `0x3FB`. **Slot 0 retains a valid saved assignment.** To move an assigned board, upload once with a free fixed slot, verify it and return to slot 0 with E2PROM intact. A chip erase or bootloader rewrite can clear the assignment.

If readback fails, the worker stays at `0x30`. Check the E2PROM configuration before retrying. Only shared-image builds accept `assign`. A fixed-slot build retries its configured slot at restart.

### First test

1. Connect **one unassigned worker**. Open the master's serial monitor at **115200 baud** with a newline terminator and send `scan`. Wait for the scan to finish.
2. If `0x30` responds and W01 is free, send `assign 1`. Skip assignment if the board already has the intended address.
3. Power-cycle the worker and send `scan` again. W01 should respond at `0x10`. The worker LED flashes twice at startup.
4. Under **Settings → Mining Settings → Workers**, include and enable the slot. Check **Information** for the clock and the dashboard for firmware **1.1.0**. Restart the master after changing a board or clock if it still shows the previous identity.
5. On a test rig, run **Local diagnostics**. Check the warm-up result (`nonce=50`) and the subsequent result (`nonce=1000`). The setting affects the whole rig. One LED flash marks the master's first complete read of a solved result. Pool acceptance is reported separately by the master.

**Identification.** The LGT8F328P and ATmega328P both report `1E 95 0F`. The LGT hardware build sets bit 1 in the [identification reply](#get_device_info-i²c-v1-extension). Both masters in this package display **LGT8F328P** at 16 and 32 MHz. The simulator keeps the ATmega328P identity.

**Upgrading at 16 MHz.** Upload the worker and the master from this package, even if their version labels already match. Restart the master to refresh its cached device information. An earlier worker without the flag still appears as ATmega328P at 16 MHz. At 32 MHz the updated masters retain clock-based detection for earlier workers.

## Arduino IDE

1. Under **Preferences → Additional Boards Manager URLs**, add the [LGT8fx package index](https://raw.githubusercontent.com/dbuezas/lgt8fx/master/package_lgt8fx_index.json). Install **LGT8fx Boards 3.4.0** in Boards Manager.
2. Open the [sketch](LGT8F328P_Worker_firmware.ino) and choose **Tools → Board → LGT8F328**.

| Tools menu | 32 MHz (default) | 16 MHz |
| --- | --- | --- |
| Variant | 328P-LQFP32 | 328P-LQFP32 |
| Clock Source | Internal 32MHz | Internal 32MHz |
| Clock Divider | 1 | 2 |
| E2PROM size | 1 KB | 1 KB |
| Upload speed | 57600 | 57600 |

3. Select the serial port. Click **Verify**, check the flash and SRAM summary, then click **Upload**. Confirm the clock in the master's **Information** page.

## Arduino CLI

Run these commands in the sketch folder. Replace `COM6` with the worker's port. Install the core once.

~~~sh
arduino-cli core update-index --additional-urls https://raw.githubusercontent.com/dbuezas/lgt8fx/master/package_lgt8fx_index.json
arduino-cli core install lgt8fx:avr@3.4.0 --additional-urls https://raw.githubusercontent.com/dbuezas/lgt8fx/master/package_lgt8fx_index.json
~~~

**32 MHz · divider 1**

~~~sh
arduino-cli compile --fqbn lgt8fx:avr:328:variant=modelP,clock_source=internal,clock_div=1,e2prom=1k,upload_speed=57600 .
arduino-cli upload --port COM6 --fqbn lgt8fx:avr:328:variant=modelP,clock_source=internal,clock_div=1,e2prom=1k,upload_speed=57600 .
~~~

**16 MHz · divider 2**

~~~sh
arduino-cli compile --fqbn lgt8fx:avr:328:variant=modelP,clock_source=internal,clock_div=2,e2prom=1k,upload_speed=57600 .
arduino-cli upload --port COM6 --fqbn lgt8fx:avr:328:variant=modelP,clock_source=internal,clock_div=2,e2prom=1k,upload_speed=57600 .
~~~

## PlatformIO

Open the [project root](../../platformio.ini) or this [sketch folder](platformio.ini). In **Project Tasks**, choose the environment, then **Build** or **Upload**. Both projects import [boards.ini](boards.ini). The standalone worker defaults to `worker_lgt8f328p_32`. The repository defaults to the D1 mini master, so specify `-e` at the root.

| Environment | CPU | Oscillator | Divider | Serial upload |
| --- | ---: | --- | ---: | ---: |
| `worker_lgt8f328p_32` | 32 MHz | Internal 32 MHz | 1 | 57600 baud |
| `worker_lgt8f328p_16` | 16 MHz | Internal 32 MHz | 2 | 57600 baud |

Choose one of these command pairs for the connected board.

~~~sh
pio run -e worker_lgt8f328p_32
pio run -e worker_lgt8f328p_32 -t upload --upload-port COM6
~~~

~~~sh
pio run -e worker_lgt8f328p_16
pio run -e worker_lgt8f328p_16 -t upload --upload-port COM6
~~~

The standalone `simavr_check` target uses a 16 MHz ATmega328P fallback. It cannot validate LGT-specific watchdog timing, flash mapping or E2PROM behavior. Do not upload it to an LGT board.

## Performance

**Verified builds for worker 1.1.0.** Arduino CLI 1.6.0 and PlatformIO 6.1.19 produced identical flash images for each clock using LGT8fx Boards 3.4.0, AVR-GCC 7.3.0, `WORKER_SLOT 0`, the default watchdog and 1 KB of E2PROM.

| Profile | Program flash / limit | Flash free | Global SRAM / limit | SRAM left for stack and locals |
| --- | ---: | ---: | ---: | ---: |
| `worker_lgt8f328p_32` | 25,444 / 29,696 B (85.7%) | 4,252 B | 835 / 2,048 B (40.8%) | 1,213 B |
| `worker_lgt8f328p_16` | 25,452 / 29,696 B (85.7%) | 4,244 B | 835 / 2,048 B (40.8%) | 1,213 B |

In both builds, the `.text.ducoMega328` section of `duco_hash_lgt.S` occupies **21,570 B** within the flash totals above. Static SRAM includes 832 B of `.bss` and 3 B of `.noinit`. The measured branch displacements in the assembly object ranged from −62 to +34 words for BR7 and from −1,117 to +1,672 words for RCALL. Both ranges fit the instruction limits.

**Earlier performance tests.** The following rates predate these builds. The compilation checks measured memory use only.

**Reported hardware result.** The supplied worker guide records **9,540.8 H/s** for one board at 32 MHz. No hardware result was provided at 16 MHz.

**Earlier simulations.** The original guide reports the following `computeUs` values and rates using the older `nonce + 1` convention. Times exclude idle time, I²C transfer and pool latency.

| Clock | Local diagnostic (nonce 1,000) | Simulated H/s | Long job (nonce 65,499) | Simulated H/s |
| --- | ---: | ---: | ---: | ---: |
| 32 MHz | 106,948 µs | 9,359.7 | 6,862,528 µs | 9,544.6 |
| 16 MHz | 213,896 µs | 4,679.8 | 13,725,056 µs | 4,772.3 |

The included 1.1.3 masters use the cached identity of an identified LGT8F328P 1.1.0 at 16 or 32 MHz to infer the number of attempts. The dashboard, serial log and pool submission use the same rate. An unmarked 16 MHz worker retains the previous calculation. The answer and elapsed time pass through unchanged.

## Engine Protocol and Source

The core applies the clock divider before `setup()`. The worker stops Arduino Timer0 and uses Timer1 at `F_CPU / 64` with a 24-bit overflow counter. A tick lasts 2 µs at 32 MHz and 4 µs at 16 MHz. The foreground loop and engine service the watchdog. I²C interrupts alone cannot keep a stalled foreground loop alive.

The master sends three CRC-checked frames, `BEGIN` (28 bytes), `TAIL` (24 bytes) and `START` (24 bytes). Only a matching, complete sequence commits a job. A partial transfer reports `Loading` without overwriting the active job or completed result. A failed CRC, bus error, stalled SCL for about 100 ms or missing continuation for about 1.15 s discards the pending upload.

The 19-byte status reply uses little-endian fields. Byte 3 distinguishes `Found` (4) from `Exhausted` (5), even when both report 65,500. Bytes 10–13 contain `computeUs`, bytes 14–17 contain `idleMs` and byte 18 contains the CRC-8.

### GET_DEVICE_INFO (I²C v1 extension)

Write `05 1B`, issue a STOP or repeated START, then read 13 bytes. The next normal read returns the 19-byte status. The identification read leaves the job intact. The CRC uses polynomial `0x07`, MSB first, no reflection, initialization `0x00` and final XOR `0x00`.

| Bytes (zero-based) | Field |
| --- | --- |
| 0–2 | Build signature `1E 95 0F` |
| 3–6 | Configured `F_CPU` in Hz, unsigned 32-bit little-endian |
| 7–9 | Worker version `01 01 00` |
| 10 | Protocol `01` |
| 11 | Capabilities `03` on LGT hardware. Bit 0 (`0x01`) declares identification support and bit 1 (`0x02`) marks an LGT8F328P build. Bits 2–7 are reserved. |
| 12 | CRC-8 of bytes 0–11 |

| Profile | Expected 13-byte reply for 1.1.0 |
| --- | --- |
| 32 MHz | `1E 95 0F 00 48 E8 01 01 01 00 01 03 0A` |
| 16 MHz | `1E 95 0F 00 24 F4 00 01 01 00 01 03 09` |

### Source files

| File | Purpose |
| --- | --- |
| [LGT8F328P_Worker_firmware.ino](LGT8F328P_Worker_firmware.ino) | Arduino entry points |
| [Config.h](Config.h) | Target checks, slot, watchdog, LED bit and polarity |
| [Worker.h](Worker.h) | Firmware version, slot checks and worker declarations |
| [Worker.cpp](Worker.cpp) | TWI, timing, watchdog, E2PROM, identification and status LED |
| [duco_hash.h](duco_hash.h) | Shared workspace and C ABI declarations |
| [duco_hash_lgt.S](duco_hash_lgt.S) | LGT8XM assembly engine and AVR5 simulator fallback |
| [Bus.h](Bus.h) | Protocol v1 commands, slot map, fields and CRC-8 |
| [boards.ini](boards.ini) | Shared LGT8fx 3.4.0 hardware profiles |
| [platformio.ini](platformio.ini) | Standalone project, source selection and simulator profile |

[Worker overview](../README.md) · [Project documentation](../../README.md)
