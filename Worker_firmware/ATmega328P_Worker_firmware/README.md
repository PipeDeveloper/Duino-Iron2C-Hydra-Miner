# ATmega328P worker firmware

**Worker 1.2.0 · I²C protocol v1 · ESP8266 Master 1.0.0**

This sketch runs the DUCO-S1A worker on the ATmega328P. The ESP8266 can schedule it alongside the other AVR models on the same bus. Each chip needs a unique slot and receives its own DUCO-S1A jobs.

## Arduino IDE

1. Open `ATmega328P_Worker_firmware.ino` in this directory. Extract the release into a fresh folder and keep the supplied C++, header and assembly files beside the sketch. The sketch uses the AVR core and bundled hash implementation.
2. Select the board and upload method that match your chip.

   | Hardware | Board and upload |
   | --- | --- |
   | Custom PCB with ISP | Add the [MiniCore board index](https://mcudude.github.io/MiniCore/package_MCUdude_MiniCore_index.json) in Preferences, then install **MiniCore 3.1.3** in Boards Manager. Choose **MiniCore → ATmega328**, **Variant → 328P / 328PA**, the actual clock, **No bootloader** and your ISP programmer. Use **Sketch → Upload Using Programmer**. |
   | Custom PCB with an existing MiniCore UART0 bootloader | Choose the same board, variant and clock, select **Yes (UART0)** and the serial port, then **Upload**. |
   | Arduino Uno R3 with its factory bootloader | Install **Arduino AVR Boards**. Select **Arduino Uno**, select the USB port and click **Upload**. This board profile uses 16 MHz. |

3. Before uploading, choose the address mode in [Config.h](Config.h) as described below. On a custom PCB, match the board clock setting to the oscillator and clock fuses already in use. The firmware reports this setting as `F_CPU` and uses it to time each job. Click **Verify** to compile and read the program-storage and SRAM lines before uploading.
4. At power-up the worker flashes `LED_BUILTIN` twice. Set `LED_ACTIVE_LOW` to `1` for an active-low LED. A single flash during mining means the Wemos has read a completed result. The pool verdict is available in the Wemos console.

## Connect and assign the worker

| Signal | ATmega328P | Wemos D1 mini |
| --- | --- | --- |
| SDA | PC4 (Uno A4) | D2 / GPIO4 |
| SCL | PC5 (Uno A5) | D1 / GPIO5 |
| Ground | GND | GND |

Use the existing [I²C bus wiring and voltage-level guidance](../../README.md#hardware). All workers share the same address map. W01–W32 use `0x10`–`0x2F`, W33–W36 use `0x31`–`0x34`, and `0x30` is reserved for assignment.

- **Fixed slot.** Set `WORKER_SLOT` to a free slot from 1 to 36 before compiling. For example, use `13` for W13 at `0x1C` when W01–W12 are occupied. The worker stores the selected address on startup.
- **Shared image (default).** Leave `WORKER_SLOT` at `0`. A blank chip starts at `0x30`. Connect only one unassigned worker at a time. On the Wemos USB serial monitor (115200 baud, newline), send `scan`, then `assign 13` if W13 is free. Send `scan` again to check the assigned address. Already assigned workers can stay connected.
- **Persistence.** The last two EEPROM bytes hold the address and its complement (`0x3FE` and `0x3FF` on the 328P). With an invalid pair, shared-image mode imports a legacy numeric slot of 1–12 from EEPROM byte 0 if present. An ISP chip erase can clear the address depending on the EESAVE fuse.

In **Settings → Mining Settings → Workers**, set **Worker count** to the highest slot in use, enable the new slot and save. Worker count controls polling. Physical address assignment is a separate step.

## Arduino CLI

From this sketch directory, the following example targets a standard Uno R3 with its factory bootloader. Replace `COM6` with the board's serial port.

~~~sh
arduino-cli core install arduino:avr
arduino-cli compile --fqbn arduino:avr:uno .
arduino-cli upload --fqbn arduino:avr:uno --port COM6 .
~~~

For a custom PCB with MiniCore, install the package using the board index above. Use `arduino-cli board details -b MiniCore:avr:328` to see its clock and variant options. For example, an external 16 MHz board with an ISP programmer uses `MiniCore:avr:328:variant=modelP,clock=16MHz_external,bootloader=no_bootloader`.

## PlatformIO

Open this sketch directory or the repository root. Select **Project Tasks → worker328p → General → Build** to compile, or **Upload** to program using USBasp. The [module configuration](platformio.ini) selects MiniCore, board `ATmega328P`, a 16 MHz build clock and USBasp. Set `board_build.f_cpu` to the actual clock before building. The clock setting controls compilation. Fuses are configured separately.

~~~sh
pio run -e worker328p
pio run -e worker328p -t upload
~~~

## Verify on the Wemos

1. In **Dashboard → Workers**, the assigned slot should show **ATmega328P** and firmware **1.2.0**. **Settings → Information** also shows the configured clock. Wemos 0.5.5 already includes the catalog entry.
2. For a bench test, select **Local diagnostics** in Mining Settings. The Wemos checks nonce 50 on its first test job and nonce 1000 on subsequent jobs. Look for a successful result from the new slot in the Wemos serial monitor. This setting applies to the entire rig.
3. Select **Mine in pool** and save to resume pool jobs. Check the new worker for an accepted share in the console. To compare versions on your board, keep the clock, worker slot and polling configuration constant. Record the median compute time for 30 consecutive nonce-1000 jobs in Local diagnostics. This vector takes 1001 attempts; divide 1001 by the compute time in seconds for H/s.

## ATmega328P performance

[Compare the current AVR workers](../README.md#program-flash-and-hashrate).

Worker 1.2.0 retains the expanded SHA-1 message schedule in SRAM. After a decimal digit changes, a flash-resident routine applies its XOR contribution to the affected bytes. A carry can update several digits. Starting a job or changing the number of digits rebuilds the schedule. The worker keeps the five compression words in AVR registers and shares rotation work between adjacent rounds. Candidates passing the round-76 filter complete all 80 rounds and must match the full 160-bit target.

The source includes both [schedule updates](sha1_delta.S) and [compression rounds](sha1_rounds.S). The AVR assembler generates the digit-specific instructions at build time. Keep both uppercase `.S` files beside the sketch when copying it into Arduino IDE. The same source builds under both the root and standalone `worker328p` PlatformIO environments.

| ATmega328P at 16 MHz | 1.0.0 | 1.1.0 | 1.2.0 |
| --- | ---: | ---: | ---: |
| Nonce 1000, median of three jobs | 1.418140 s / 705.9 H/s | 0.707500 s / 1,414.8 H/s | 0.296328 s / 3,378.0 H/s |
| Nonce 10000, one job | 14.165488 s / 706.0 H/s | 7.062784 s / 1,416.0 H/s | 2.940708 s / 3,400.9 H/s |
| Program flash | 4,448 B | 22,214 B | 29,120 B |
| Global SRAM | 414 B | 412 B | 614 B |

These are simulated measurements of the complete firmware at 16 MHz under simavr, using MiniCore 3.1.3, AVR-GCC 7.3.0, LTO enabled and no bootloader. The host supplied job frames to the simulated TWI interrupt handler, polled status approximately every 40 ms, requested identification during each timed job and checked reply CRCs. The rate includes nonce zero and uses the worker's reported compute time. For comparison, a direct port of the ATmega16 1.1.0 engine on the same 328P achieved 1,935.8 H/s on nonce 1000.

The MiniCore release leaves 3,648 bytes of program flash. Global SRAM leaves 1,434 bytes for stack and other runtime use. The Arduino Uno profile (Arduino AVR Boards 1.8.6) compiled at 29,164 of 32,256 bytes of available flash and 614 bytes of global SRAM.

A separate 39-job simulation checked independent SHA-1 targets across decimal transitions, the 65,500 nonce limit, exhausted searches and altered targets sharing the final digest word. The harness also replaced an unfinished job with a different job while polling the worker. Physical-board measurements can be compared using the diagnostic procedure above.

## Protocol and source

The [protocol header](Bus.h) is identical to those in the ATmega8 and Wemos sketches. Mining uses the same 28/24/24-byte job frames and 19-byte status reply. The independent `GET_DEVICE_INFO` request (`05 1B`) selects a 13-byte reply for the next read, including during a mining job.

| Bytes (zero-based) | Value |
| --- | --- |
| 0–2 | MCU signature from the AVR device header, `1E 95 0F` for ATmega328P |
| 3–6 | Configured `F_CPU` in Hz, least significant byte first |
| 7–9 | Worker version in major, minor, patch order |
| 10–11 | Protocol `01`, capabilities `01` |
| 12 | CRC-8 of bytes 0–11, polynomial `07`, initial value and final XOR zero, no reflection |

The master reads the reply on detection and caches it for the dashboard. The [ATmega8 protocol guide](../ATmega8_Worker_firmware/README.md) describes the common wire format. See [duco_hash.cpp](duco_hash.cpp) for job preparation and the final digest check, and the [upstream license](../../LICENSE-Duino-Coin.txt) for the bundled Duino-Coin code.

Hardware references · [Microchip signature table](https://onlinedocs.microchip.com/oxy/GUID-CBDC1838-0100-4F26-A45A-134958193C3B-en-US-4/GUID-5A8FB4BC-BC6B-47F2-AACE-6B6B107D5E8A.html) · [Arduino Uno R3 and pinout](https://docs.arduino.cc/hardware/uno-rev3/)
