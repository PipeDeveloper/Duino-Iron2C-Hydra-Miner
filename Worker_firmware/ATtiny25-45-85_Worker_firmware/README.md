# ATtiny25 / ATtiny45 / ATtiny85 worker firmware

**Worker 1.0.0 · ESP8266 and ESP32 masters · Hydra I²C protocol v1**

One sketch supports the ATtiny25, ATtiny45 and ATtiny85. Both Hydra masters use the build target's three-byte signature to identify the model. The firmware version and configured clock are reported separately.

## Before compiling

- Open [ATtiny25-45-85_Worker_firmware.ino](ATtiny25-45-85_Worker_firmware.ino) in the `ATtiny25-45-85_Worker_firmware/` directory. Keep both uppercase `.S` files, the headers and `Worker.cpp` in that folder.
- Check the chip marking and the clock source. The clock configuration, fuses and build setting for `F_CPU` must agree. The master displays the configured frequency, which may differ from the actual oscillator frequency.
- Leave the three `TARGET_ATTINYxx` lines in [Config.h](Config.h) commented out. [Profile.h](Profile.h) selects the profile from the compiler target.

| Chip | Profile | Signature | PlatformIO at 16 MHz | PlatformIO at 16.5 MHz |
| --- | --- | --- | --- | --- |
| ATtiny25 | `TARGET_ATTINY25` | `1E 91 08` | `worker_attiny25_16` | `worker_attiny25_16m5` |
| ATtiny45 | `TARGET_ATTINY45` | `1E 92 06` | `worker_attiny45_16` | `worker_attiny45_16m5` |
| ATtiny85 | `TARGET_ATTINY85` | `1E 93 0B` | `worker_attiny85_16` | `worker_attiny85_16m5` |

## Wiring, address and first test

| Signal | AVR port | Physical pin (DIP-8) | ESP8266 master default |
| --- | --- | :---: | --- |
| SDA | PB0 (SDA / MOSI) | Pin 5 | GPIO4 |
| SCL | PB2 (SCL / SCK) | Pin 7 | GPIO5 |
| Status LED | PB1 (MISO) | Pin 6 | — |
| Supply | VCC | Pin 8 | Match the supply to the MCU and clock |
| Ground | GND | Pin 4 | GND |

Use the pins selected in **General Settings** if the master has been reconfigured. On the ESP32 DevKit V1, the defaults are GPIO21 for SDA and GPIO22 for SCL. Start with the default 100 kHz bus. Check supply levels and pull-ups against the [hardware guide](../../README.md#hardware). Disconnect the master from the shared ISP pins while programming.

### Worker addresses

Choose the slot in **[Config.h](Config.h)** before compiling. The default lets all chips of the same model and clock share one image.

~~~cpp
#define WORKER_SLOT 0
~~~

| Setting | What to do |
| --- | --- |
| `0` · shared image | Program each chip and assign its address from the master. A blank worker listens at `0x30`. |
| `1`–`36` · fixed slot | Choose a unique slot, rebuild and upload to that chip. For example, `#define WORKER_SLOT 1` selects W01 at `0x10` on startup. |

W01–W32 use `0x10`–`0x2F`. W33–W36 use `0x31`–`0x34`. The last two EEPROM bytes store the address and its complement. The master reserves `0x30` for unassigned workers.

For a shared image, connect **one unassigned worker at a time**. Open the master's serial monitor at **115200 baud** with a **newline** terminator. If W01 is free, send the following commands one at a time.

~~~text
scan
assign 1
scan
~~~

The first scan should show `0x30 UNASSIGNED` and the second `0x10 worker`. Power-cycle the worker and scan again to check that the address persisted. For a fixed slot, skip assignment and verify the address with `scan`.

### First test

1. In **Settings → Mining Settings → Workers**, set **Worker count** to the highest assigned slot, enable the relevant slots and save.
2. Check **Dashboard → Workers** for the chip model and firmware **1.0.0**. Confirm the configured clock in **Settings → Information**. The LED on PB1 flashes twice at startup. Set `LED_ACTIVE_LOW` to `1` before uploading if the LED is active-low.
3. Select **Mining Settings → Mining → Operating mode → Local diagnostics** and save. This affects the entire rig. The master checks nonce 50 first, then repeats nonce 1000. For W01, look for `W01 OK nonce=1000` on the serial monitor.
4. Return to **Mine in pool** and save. Check the master's **Console** for the pool verdict.

## Arduino IDE

1. Install [ATTinyCore](https://github.com/SpenceKonde/ATTinyCore) in Arduino IDE and open the sketch above.
2. Select the ATtiny25/45/85 family without a bootloader. Under **Tools → Chip**, select the physical MCU.
3. Select the clock matching the hardware, enable LTO and choose the ISP programmer. Check the clock options available in your installed core.
4. Click **Verify**, check the flash and SRAM totals, then use **Sketch → Upload Using Programmer**.

For a new chip or a deliberate fuse change, apply the selected settings through **Tools → Burn Bootloader** before assigning the worker address. Recheck the slot after any chip erase.

## Arduino CLI

Run these commands from the sketch directory with ATTinyCore 1.5.2 installed. Select the fully qualified board name (FQBN) for the chip and PLL clock. The [Arduino CLI workflow](../../.github/workflows/arduino-build.yml) uses these same six profiles.

| MCU | Clock | FQBN |
| --- | --- | --- |
| ATtiny25 | 16 MHz | `ATTinyCore:avr:attinyx5:chip=25,clock=16pll,LTO=enable` |
| ATtiny25 | 16.5 MHz | `ATTinyCore:avr:attinyx5:chip=25,clock=165pll,LTO=enable` |
| ATtiny45 | 16 MHz | `ATTinyCore:avr:attinyx5:chip=45,clock=16pll,LTO=enable` |
| ATtiny45 | 16.5 MHz | `ATTinyCore:avr:attinyx5:chip=45,clock=165pll,LTO=enable` |
| ATtiny85 | 16 MHz | `ATTinyCore:avr:attinyx5:chip=85,clock=16pll,LTO=enable` |
| ATtiny85 | 16.5 MHz | `ATTinyCore:avr:attinyx5:chip=85,clock=165pll,LTO=enable` |

For example, compile and upload the default ATtiny85 profile at 16 MHz with USBasp. For a different chip or clock, replace the FQBN in **both** commands and rebuild before uploading.

~~~sh
arduino-cli compile --fqbn ATTinyCore:avr:attinyx5:chip=85,clock=16pll,LTO=enable --output-dir build/isp .
arduino-cli upload --fqbn ATTinyCore:avr:attinyx5:chip=85,clock=16pll,LTO=enable --programmer usbasp --input-dir build/isp .
~~~

## PlatformIO

Open the [repository root](../../platformio.ini) or this sketch folder in PlatformIO. All six profiles in [boards.ini](boards.ini) use `platformio/atmelavr@5.1.0` and USBasp. In **Project Tasks**, select the [environment for your chip and clock](#before-compiling), then choose **General → Build** or **Upload**.

The [standalone project](platformio.ini) defaults to **ATtiny85 at 16 MHz** (`worker_attiny85_16`). From this folder, build the default profile with `pio run`. The root defaults to `master_esp8266_wemos_d1_mini`, so specify a worker with `-e`.

For example, the following commands build and upload the 16 MHz ATtiny85 profile from either directory.

~~~sh
pio run -e worker_attiny85_16
pio run -e worker_attiny85_16 -t upload
~~~

Choose an environment ending in `_16` for 16 MHz or `_16m5` for 16.5 MHz. Both settings use the ATTinyCore PLL profile (`board_build.clock_source = 6`). The build sets `F_CPU`. It does not program fuses or calibrate the oscillator. This worker uses its own startup code, so verify the actual clock separately, especially at 16.5 MHz.

GitHub Actions builds all six profiles with PlatformIO and Arduino CLI (ATTinyCore 1.5.2). Arduino CLI uses `clock=16pll` or `clock=165pll` and `LTO=enable`. These checks compile and link the firmware without programming hardware.

The standalone `test_attinyx5_simavr` environment targets an ATmega328P with TWI. It cannot validate the ATtiny USI peripheral.

## Performance

These simulation results cover each chip at both nominal clock frequencies. A result of **nonce 1000** covers 1,001 attempts, including zero. The net rate uses simulated processing time. The master derives its rate from the elapsed time reported by the worker. All figures in this table are approximate and exclude pool and network delays.

| Profile | Clock | Cycles/hash | Time for nonce 1000 | Net simulated H/s | H/s reported to master |
| --- | ---: | ---: | ---: | ---: | ---: |
| `TARGET_ATTINY25` | 16 MHz | 35,793 | 2.239 s | **447.0** | 447.0 |
| `TARGET_ATTINY25` | 16.5 MHz | 35,783 | 2.171 s | **461.1** | 447.1 |
| `TARGET_ATTINY45` | 16 MHz | 8,814 | 0.5514 s | **1,815.3** | 1,815.3 |
| `TARGET_ATTINY45` | 16.5 MHz | 8,809 | 0.5344 s | **1,873.1** | 1,875.0 |
| `TARGET_ATTINY85` | 16 MHz | 4,801 | 0.3004 s | **3,332.6** | 3,332.7 |
| `TARGET_ATTINY85` | 16.5 MHz | 4,796 | 0.2910 s | **3,440.1** | 3,443.5 |

**Why the ATtiny25 shows 447.1 H/s at 16.5 MHz.** This profile uses the 16 MHz timer conversion at both clocks. The simulation reaches 461.1 H/s, while the longer duration reported by the worker gives the master a lower rate. The ATtiny45 and ATtiny85 include a 16.5 MHz timing correction in [worker_usi.S](worker_usi.S). Physical board measurements are pending.

### Memory and result validation

All six **worker 1.0.0** builds compiled and linked without warnings using AVR-GCC 7.3.0 directly, with `-Os`, LTO, section garbage collection and no bootloader. The builds used automatic MCU selection, `WORKER_SLOT 0` and `WDT_EN 1`. The linked program includes startup code and interrupt vectors. Static SRAM excludes the stack.

| MCU | Clock | Flash used | Flash left | Static SRAM used | SRAM left before stack use |
| --- | ---: | ---: | ---: | ---: | ---: |
| ATtiny25 | 16 MHz | 1,988 / 2,048 B (97.1%) | 60 B | 95 / 128 B (74.2%) | 33 B |
| ATtiny25 | 16.5 MHz | 1,988 / 2,048 B (97.1%) | 60 B | 95 / 128 B (74.2%) | 33 B |
| ATtiny45 | 16 MHz | 3,946 / 4,096 B (96.3%) | 150 B | 135 / 256 B (52.7%) | 121 B |
| ATtiny45 | 16.5 MHz | 3,972 / 4,096 B (97.0%) | 124 B | 135 / 256 B (52.7%) | 121 B |
| ATtiny85 | 16 MHz | 8,040 / 8,192 B (98.1%) | 152 B | 372 / 512 B (72.7%) | 140 B |
| ATtiny85 | 16.5 MHz | 8,066 / 8,192 B (98.5%) | 126 B | 372 / 512 B (72.7%) | 140 B |

The Arduino and PlatformIO AVR-GCC packages produced identical flash images for each matching chip and clock. These measurements come from direct compiler runs. The benchmark table below separates assembly code size from estimated Arduino IDE flash usage.

| Chip | Clock | Assembly text (USI + SHA) | Estimated IDE flash | Peak stack incl. ISR | SRAM left at peak |
| --- | ---: | ---: | ---: | ---: | ---: |
| ATtiny25 | 16 MHz | 1,938 B (1,332 + 606) | 1,964–1,998 B | ≈20 B | ≈13 B |
| ATtiny25 | 16.5 MHz | 1,938 B (1,332 + 606) | 1,964–1,998 B | ≈20 B | ≈13 B |
| ATtiny45 | 16 MHz | 3,894 B (1,288 + 2,606) | 3,920–3,958 B | 90 B | 31 B |
| ATtiny45 | 16.5 MHz | 3,920 B (1,314 + 2,606) | 3,946–3,984 B | 92 B | 29 B |
| ATtiny85 | 16 MHz | 7,988 B (1,292 + 6,696) | 8,014–8,052 B | 26 B | 114 B |
| ATtiny85 | 16.5 MHz | 8,014 B (1,318 + 6,696) | 8,040–8,078 B | 26 B | 114 B |

The simulated stack peaks include interrupt service routines (ISRs). The ATtiny25 has 33 B available before stack use and about **13 B left at the observed peak**. Other interrupt sequences can use more stack.

For the ATtiny25, the benchmark lists 1,938 B of assembly. The 1.0.0 linker maps show 1,940 B (1,334 + 606) at both clocks. Use **1,988 B** for the complete linked program when checking the 2,048 B flash limit.

[Compare all workers](../README.md#program-flash-and-hashrate) · [Measure H/s on hardware](../README.md#measuring-hs-on-a-physical-worker)

## Engine Protocol and Source

The three ATtiny profiles use the USI peripheral for I²C and share the Hydra v1 packet layout. The master sends each job in three frames of 28, 24 and 24 bytes. A regular status read returns 19 bytes, including the job ID. The worker can answer an identification request while a job is in progress.

### GET_DEVICE_INFO (I²C v1 extension)

Write `05 1B` (opcode and CRC), send STOP and read 13 bytes. NACK the final byte and send STOP. The next read returns normal status. A new write cancels a pending identification request.

| Bytes (zero-based) | Meaning |
| --- | --- |
| 0–2 | MCU signature in `SIGNATURE_0`, `SIGNATURE_1`, `SIGNATURE_2` order |
| 3–6 | Configured `F_CPU` in Hz, unsigned 32-bit little-endian |
| 7–9 | Worker firmware major, minor and patch |
| 10 | Protocol version (`01`) |
| 11 | Capabilities (`01` for device identification) |
| 12 | CRC-8 over bytes 0–11 |

CRC-8 uses polynomial `0x07`, initial value `0x00`, MSB first, no reflection and final XOR `0x00`. The request CRC covers the opcode. Both masters cache the identification response.

An ATtiny25 running worker 1.0.0 at a configured 16 MHz has the following identification frame.

~~~text
1E 91 08  00 24 F4 00  01 00 00  01  01  72
~~~

### Source files

| File | Role |
| --- | --- |
| [Config.h](Config.h) | Slot, LED polarity, watchdog and optional profile selection |
| [Profile.h](Profile.h) | Automatic MCU selection and firmware version |
| [worker_usi.S](worker_usi.S) | Startup, EEPROM addressing, USI communication, timer and identification |
| [duco_hash_tiny.S](duco_hash_tiny.S) | Assembly engine for the three ATtiny profiles |
| [Bus.h](Bus.h) | Commands, packet layout, slot mapping and CRC-8 |
| [Worker.cpp](Worker.cpp) | Auxiliary TWI implementation for the ATmega328P test target |

[ESP8266 master guide](../../Master_firmware/ESP8266_Master_firmware/README.md) · [ESP32 master guide](../../Master_firmware/ESP32_Master_firmware/README.md) · [Changelog](../../CHANGELOG.md) · [Upstream Duino-Coin license](../../LICENSE-Duino-Coin.txt)
