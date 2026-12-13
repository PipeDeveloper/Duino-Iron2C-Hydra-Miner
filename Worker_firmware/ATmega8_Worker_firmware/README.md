# ATmega8 worker firmware

**ATmega8 / ATmega8A · Worker 1.1.0 · I²C protocol v1**

Each worker receives one DUCO-S1A job, searches the nonce range and returns its result to the controller. This sketch builds independently from the ESP8266 master.

[Arduino IDE](#arduino-ide) · [Arduino CLI](#arduino-cli) · [PlatformIO](#platformio) · [Worker addresses](#worker-addresses) · [Verification](#verification) · [Worker flash and benchmarks](../README.md#program-flash-and-hashrate) · [Project overview](../../README.md)

## Before compiling

- Keep [ATmega8_Worker_firmware.ino](ATmega8_Worker_firmware.ino) in the `ATmega8_Worker_firmware` directory with the supplied C++ and header files. Extract each release into a fresh folder so Arduino IDE uses only its current source files. MiniCore, avr-libc and the bundled hash implementation provide the required code.
- Identify the actual clock and upload method. The example builds cover external 16 MHz with a UART bootloader and internal 8 MHz with USBasp. The oscillator, fuse settings and compile-time frequency must agree.
- Connect **PC4 / SDA** to Wemos **D2 / GPIO4**, **PC5 / SCL** to **D1 / GPIO5** and use a common ground. Check supply levels and the pull-ups for the 3.3 V Wemos GPIOs.
- Choose the slot before compiling. Keep `WORKER_SLOT` at `0` for one shared image, or select a fixed slot from `1` to `36` for chips already on a common bus. Read [Worker addresses](#worker-addresses) before programming a populated board.

## Arduino IDE

In Arduino IDE 2, open **Preferences → Additional Boards Manager URLs** and add the MiniCore index.

~~~text
https://mcudude.github.io/MiniCore/package_MCUdude_MiniCore_index.json
~~~

In **Boards Manager**, install **MiniCore by MCUdude 3.1.3**. No additional Library Manager packages are required.

1. Open [ATmega8_Worker_firmware.ino](ATmega8_Worker_firmware.ino) and choose **Tools → Board → MiniCore → ATmega8**.
2. Match **Clock** to the actual oscillator and fuse settings. Select **LTO enabled** and **EEPROM retained**. Choose your upload method below.
3. Set `WORKER_SLOT` in [the worker configuration](Config.h) using the [addressing instructions](#worker-addresses). Click **Verify**.
4. Upload to the intended chip and check for two LED flashes at startup.

| Programming method | MiniCore setting | Upload action |
| --- | --- | --- |
| Existing compatible UART bootloader | **Yes (UART0)** | Select the serial port and click **Upload**. |
| ISP, for example USBasp | **No bootloader** | Select the programmer and use **Sketch → Upload Using Programmer**. |

On a new AVR, or when changing fuses, connect an ISP programmer and use **Tools → Burn Bootloader** after selecting the clock, EEPROM and bootloader options. MiniCore uses this step to set the fuses even with **No bootloader** selected. This operation can erase the application and stored address. A chip fused for an external clock needs that clock to operate. For an already programmed board, keep its working settings unless a change is intentional.

## Arduino CLI

Install [Arduino CLI](https://arduino.github.io/arduino-cli/latest/installation/) and run the commands from the directory containing this README. The examples use Arduino CLI 1.6.0. Run `arduino-cli config init` once if you need to create a CLI configuration file.

~~~sh
arduino-cli config add board_manager.additional_urls https://mcudude.github.io/MiniCore/package_MCUdude_MiniCore_index.json
arduino-cli core update-index
arduino-cli core install MiniCore:avr@3.1.3
arduino-cli board list
~~~

### Worker with an external 16 MHz clock and UART bootloader

Set the worker number before compiling. Replace `COM6` with the port of the AVR serial adapter.

~~~sh
arduino-cli compile --fqbn MiniCore:avr:8:clock=16MHz_external,bootloader=uart0,eeprom=keep,LTO=Os_flto --clean --build-path .build/worker-uart --output-dir build/worker-uart .
arduino-cli upload --fqbn MiniCore:avr:8:clock=16MHz_external,bootloader=uart0,eeprom=keep,LTO=Os_flto --port COM6 --input-dir build/worker-uart .
~~~

### Worker with an internal 8 MHz clock and USBasp

This example assumes the AVR fuses already select the internal 8 MHz oscillator. Match the clock option to your hardware. Use `arduino-cli board details -b MiniCore:avr:8` to list the available values.

~~~sh
arduino-cli compile --fqbn MiniCore:avr:8:clock=8MHz_internal,bootloader=no_bootloader,eeprom=keep,LTO=Os_flto --clean --build-path .build/worker-isp --output-dir build/worker-isp .
arduino-cli upload --fqbn MiniCore:avr:8:clock=8MHz_internal,bootloader=no_bootloader,eeprom=keep,LTO=Os_flto --programmer usbasp --input-dir build/worker-isp .
~~~

The worker application image is `ATmega8_Worker_firmware.ino.hex`. The worker writes its address at runtime, so a generated `.eep` file may contain no data.

## PlatformIO

Open the repository root or this sketch directory containing [platformio.ini](platformio.ini) in **VS Code with PlatformIO IDE**, or use [PlatformIO Core](https://docs.platformio.org/en/latest/core/installation/index.html) from a terminal. PlatformIO downloads its own packages. The [worker configuration](platformio.ini) uses `platformio/atmelavr@5.1.0`, board `ATmega8`, a 16 MHz clock and a USBasp programmer. For 8 MHz, change `board_build.f_cpu = 8000000L` under `[env:worker]`. This value affects compilation only. Set the fuses separately if the existing clock selection needs to change.

In VS Code choose **Project Tasks → worker → Build**. The first command below builds `.pio/build/worker/firmware.hex`. Run the second only with the intended chip connected to the ISP programmer. For a UART bootloader, use the IDE or CLI instructions above.

~~~sh
pio run -e worker
pio run -e worker -t upload
~~~

## Worker addresses

In **Settings → Mining Settings → Workers** on Wemos 0.4.4, set **Worker count** to the highest slot in use and enable the assigned slots. This changes the polling list. Assign physical addresses separately.

| Slot | 7-bit I²C address | Firmware |
| --- | --- | --- |
| W01–W12 | `0x10`–`0x1B` | 0.2.5, 0.3.0 or later |
| W13–W32 | `0x1C`–`0x2F` | 0.3.0 or later |
| Unassigned | `0x30` | Connect only one unassigned AVR |
| W33–W36 | `0x31`–`0x34` | 0.3.0 or later |

For example, `assign 36` assigns `0x34`. The address sequence skips `0x30`. An optional display uses `0x3C` or `0x3D`.

**Fixed slots for an assembled board.** Set `#define WORKER_SLOT 1`, upload to the first AVR, then repeat with a different number for each chip. Each fixed build writes its address to EEPROM. Return the source setting to `0` before sharing the project.

**One shared image for individually accessible workers.** Leave `WORKER_SLOT` at `0`. The AVR first reads the address and its complement from the last two EEPROM bytes. If that pair is invalid, it can import a legacy numeric slot from 1 to 12 stored at EEPROM byte 0. A blank chip waits at `0x30`.

Only **one unassigned worker** may be connected at `0x30` during assignment. Several chips sharing that address could all accept the same command. Open the Wemos serial monitor, wait for `I2C: workers enabled.` and send each line separately.

~~~text
scan
assign 1
scan
~~~

The first scan should show `0x30 UNASSIGNED`. After assignment, expect `0x10 worker`. Power-cycle the worker and scan again before adding the next one. Use the next free slot each time. Set the Wemos serial monitor to 115200 baud and send a newline after each command.

The controller also accepts `asignar N`. If you reprogram through ISP, address retention during chip erase depends on the existing EESAVE fuse. Verify the slot with `scan` after a new upload.

## Verification

1. At power-up, expect **two LED flashes**. The default uses `LED_BUILTIN` active high. For an active-low LED, set `LED_ACTIVE_LOW` to `1` in [Config.h](Config.h) before compiling.
2. Open **Mining Settings → Mining → Operating mode → Local diagnostics** on the [Wemos controller](../../Master_firmware/ESP8266_Master_firmware/README.md#first-boot). Save and restart. The first test uses nonce 50, then repeats nonce 1000. Check for `OK nonce=1000` on the Wemos serial monitor.
3. A single flash means the Wemos read a complete solution over I²C. Pool acceptance is a separate event. Switch back to **Mine in pool**, save and check **Console** for the pool verdict.

Worker 1.1.0 uses the compact DUCO-S1A engine from the ATmega16 1.0.0 release. It caches the state after the ten fixed prefix rounds, reuses a 16-word schedule buffer, and checks the full 160-bit digest for candidates passing the round-76 filter.

At 16 MHz, release 1.1.0 compiled to **6,264 bytes of program flash** and **392 bytes of global SRAM** with both MiniCore and PlatformIO. In simavr, the median nonce-1000 job took **1.152152 s** for 1,001 candidates (**868.8 H/s**). With the MiniCore UART0 profile the sketch fits within 7,808 bytes, leaving 1,544 bytes free. See the [benchmark settings](../README.md#program-flash-and-hashrate) and the [physical-board procedure](../README.md#measuring-hs-on-a-physical-worker).

If `scan` shows `0x30 UNASSIGNED`, finish the assignment before expecting a mining slot. When the LED timing or reported speed looks wrong, compare the actual oscillator and fuses with the selected clock. A build that reports an empty `.eep` file can still be valid. Confirm the upload completed and check the startup flashes and I²C response.

## GET_DEVICE_INFO (I²C v1 extension)

After addressing the worker for writing, send `05 1B` and STOP. Address it for reading and clock exactly 13 bytes, NACK the last byte and STOP. The new command has no job ID. A valid write selects one info read. The following read returns normal status again. A new write also cancels an unread selection. The command works during a job and at the provisioning address.

| Byte offset | Contents |
| --- | --- |
| 0–2 | MCU signature in SIGNATURE_0, SIGNATURE_1, SIGNATURE_2 order |
| 3–6 | F_CPU in Hz, unsigned 32-bit little-endian |
| 7–9 | Worker firmware major, minor, patch as three unsigned bytes |
| 10 | I²C protocol version (1) |
| 11 | Capabilities, bit 0 = device information supported. Bits 1–7 reserved and sent as zero. Readers ignore unrecognized bits. |
| 12 | CRC-8 of bytes 0–11 |

Both CRCs use polynomial 0x07, initial value 0x00, MSB first, no reflection and final XOR 0x00. The request CRC covers only the opcode. Example response for worker 1.1.0 targeting an ATmega8 at 16 MHz:

~~~text
1E 93 07  00 24 F4 00  01 01 00  01  01  0C
~~~

The signature and clock describe the selected build target. The firmware takes the signature from the AVR device header and the clock from F_CPU. Select the correct board and oscillator in Arduino IDE. A missing signature definition stops the build. Timing, address assignment, EEPROM layout, 19-byte mining status and result LED semantics are unchanged.

## Source map

[Worker.cpp](Worker.cpp) implements the TWI interrupt handler, EEPROM addressing, job handling and LED events. [Bus.h](Bus.h) defines the shared message layout and CRC. Keep it identical to the [controller copy](../../Master_firmware/ESP8266_Master_firmware/Bus.h) when changing the protocol. [duco_hash.cpp](duco_hash.cpp) implements the compact hash engine and its inline AVR rotations. Keep the [upstream license](../../LICENSE-Duino-Coin.txt) with that code when redistributing it.
