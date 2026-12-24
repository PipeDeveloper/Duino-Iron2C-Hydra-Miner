# LGT8F328P worker firmware

**Version 1.0.0** · Internal 32 MHz · Hydra I²C protocol v1

This worker targets the 32-pin LGT8F328P MiniEVB and compatible boards. The reported hardware rate at 32 MHz is **8,607 H/s**. See [Performance](#performance) for the build configuration and memory limits.

## Before compiling

- Extract the project into a clean directory. Open [LGT8F328P_Worker_firmware.ino](LGT8F328P_Worker_firmware.ino) and keep the accompanying source files together.
- Select **LGT8fx Boards 3.4.0** and **328P-LQFP32**, even on a board with a Nano-style pin layout. Use the internal 32 MHz oscillator, divider 1 and 1 KB of emulated E2PROM.
- Match the upload speed to the installed serial bootloader. The examples use 57600 baud.
- Check [Config.h](Config.h) before uploading. The default is `#define WORKER_SLOT 0`. Set `LED_ACTIVE_LOW` to 1 only for an active-low LED.

## Wiring, address and first test

| Signal | LGT8F328P MiniEVB | ESP8266 D1 mini default | ESP32 DevKit V1 default |
| --- | --- | --- | --- |
| SDA | A4 / PC4 | GPIO4 | GPIO21 |
| SCL | A5 / PC5 | GPIO5 | GPIO22 |
| Ground | GND | GND | GND |

Check the master's configured pins in **General Settings** and follow the [bus wiring guidance](../../README.md#hardware). The default I²C target is 100 kHz.

### Worker addresses

| `WORKER_SLOT` | Startup behavior |
| --- | --- |
| `0` (default) | Load the saved address from E2PROM. If it is invalid, import a legacy slot from 1 through 12 when available. Otherwise listen at the commissioning address `0x30`. |
| `1` through `36` | Select and store the specified slot at startup. Assign a unique slot to each worker. |

The worker stores the address and its complement in the last two usable E2PROM bytes. **Slot 0 preserves a valid saved assignment.** A board previously tested with fixed slot 13 may still respond as W13 at `0x1C`. To move it, flash once with a free fixed slot, verify it, then return to slot 0 with E2PROM preserved.

W01–W32 use `0x10`–`0x2F`. W33–W36 use `0x31`–`0x34`. The address `0x30` is reserved for setup.

### First test

1. Connect only one unassigned worker at a time. Open the master's serial monitor at 115200 baud with newline enabled and send `scan`.
2. If the board responds at `0x30` and W01 is free, send `assign 1`. Choose another free number if needed. If the worker already has the intended address, skip assignment.
3. Power-cycle the worker and repeat `scan`. W01 should respond at `0x10`. The built-in LED flashes twice at startup.
4. In **Settings → Mining Settings → Workers**, include the slot in **Worker count** and enable it. On a Hydra 1.1.0 master, check **Information** for the 32 MHz clock and the dashboard for worker version **1.0.0**.
5. Run **Local diagnostics** on a test rig and check the worker response before selecting pool mode. The diagnostic setting applies to the entire rig.

The LGT8F328P can report the same signature as an ATmega328P. Both Hydra 1.1.0 masters use the reported 32 MHz clock to distinguish the LGT profile. If the dashboard displays ATmega328P, check the selected core, clock, divider and master version, then rescan.

## Arduino IDE

1. Add the [LGT8fx package index](https://raw.githubusercontent.com/dbuezas/lgt8fx/master/package_lgt8fx_index.json) under **Preferences → Additional Boards Manager URLs**. Install **LGT8fx Boards 3.4.0** in Boards Manager.
2. Open the sketch, select **LGT8F328** and apply the following Tools settings.

| Setting | Value |
| --- | --- |
| Variant | 328P-LQFP32 |
| Clock Source | Internal 32MHz |
| Clock Divider | 1 |
| E2PROM size | 1 KB |
| Upload speed | 57600 for the core bootloader |

3. Select the serial port. Click **Verify** and check the storage and SRAM summary. Click **Upload** with the correct board connected.

## Arduino CLI

From this sketch directory, replace `COM6` with the worker's serial port. The board identifier is the same one used by the Arduino CI matrix.

~~~sh
arduino-cli core update-index --additional-urls https://raw.githubusercontent.com/dbuezas/lgt8fx/master/package_lgt8fx_index.json
arduino-cli core install lgt8fx:avr@3.4.0 --additional-urls https://raw.githubusercontent.com/dbuezas/lgt8fx/master/package_lgt8fx_index.json
arduino-cli compile --fqbn lgt8fx:avr:328:variant=modelP,clock_source=internal,clock_div=1,e2prom=1k,upload_speed=57600 .
arduino-cli upload --port COM6 --fqbn lgt8fx:avr:328:variant=modelP,clock_source=internal,clock_div=1,e2prom=1k,upload_speed=57600 .
~~~

## PlatformIO

Open the repository root or this sketch directory. Select **Project Tasks → worker_lgt8f328p_32 → Build**. The shared [32 MHz environment](boards.ini) uses the LGT8fx 3.4.0 platform and a serial bootloader. The repository default remains the D1 mini master.

~~~sh
pio run -e worker_lgt8f328p_32
pio run -e worker_lgt8f328p_32 -t upload --upload-port COM6
~~~

The reference environment is `worker_lgt8f328p_32`. The [standalone configuration](platformio.ini) also retains the auxiliary 16 MHz and simulator targets. The figures below apply only to the 32 MHz hardware test.

## Performance

**8,607 H/s** was reported on an LGT8F328P at 32 MHz. The figures below come from the Arduino IDE build used for that test with fixed slot 13.

| Resource | Used | Available | Remaining | Arduino IDE usage |
| --- | ---: | ---: | ---: | ---: |
| Program flash | 29,244 B | 29,696 B | 452 B | 98% |
| Global SRAM | 677 B | 2,048 B | 1,371 B | 33% |

The SRAM remainder is shared by the stack, local variables and other runtime allocations. The default slot 0 selects a different startup path at compile time. Check the Arduino IDE size summary for that build, especially the remaining flash.

## Engine, protocol and source

| File | Purpose |
| --- | --- |
| [Config.h](Config.h) | Slot selection and LED polarity |
| [Worker.h](Worker.h) | Firmware version reported by `GET_DEVICE_INFO` |
| [Worker.cpp](Worker.cpp) | Initialization, address storage, I²C handling and worker state |
| [Bus.h](Bus.h) | Protocol v1 commands, slot map, frame sizes and CRC-8 |
| [duco_hash.h](duco_hash.h), [duco_hash.cpp](duco_hash.cpp), [sha1_rounds.S](sha1_rounds.S), [sha1_delta.S](sha1_delta.S) | Bundled worker engine |

The 13-byte identification reply includes the signature, configured clock, firmware version, protocol version, capabilities and CRC-8. Standard status replies use 19 bytes.

[Worker overview](../README.md) · [Project documentation](../../README.md)
