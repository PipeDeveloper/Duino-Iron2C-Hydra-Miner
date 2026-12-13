# ATmega168 / ATmega168P / ATmega168PA worker

**Worker 1.1.0 · I²C protocol v1 · ESP8266 Master 1.0.0**

Open [ATmega168_Worker_firmware.ino](ATmega168_Worker_firmware.ino) for a chip marked ATmega168, ATmega168P or ATmega168PA. This sketch uses the ATmega16 worker's 16 KiB SHA-1 implementation with the ATmega168 family's hardware TWI pins. A single Wemos can use a mix of supported AVRs, each assigned to a different slot.

## Arduino IDE

1. Extract the ZIP to a fresh folder. Keep the sketch, its headers, the C++ files and [sha1_rounds.S](sha1_rounds.S) together.
2. In **Tools → Board**, select **MiniCore → ATmega168**. If MiniCore is missing, add the [MiniCore board index](https://mcudude.github.io/MiniCore/package_MCUdude_MiniCore_index.json) in **File → Preferences → Additional Boards Manager URLs**, then install **MiniCore 3.1.3** in Boards Manager.
3. Select **Tools → Variant** according to the marking on your chip.

   | Chip marking | MiniCore variant | Device signature | Wemos dashboard |
   | --- | --- | --- | --- |
   | ATmega168 | 168 / 168A | `1E 94 06` | ATmega168/168A |
   | ATmega168P or ATmega168PA | 168P / 168PA | `1E 94 0B` | ATmega168P/PA |

4. Select the clock already used on the board and enable **Compiler LTO**. Use **External 16 MHz** for a chip configured for a 16 MHz crystal or external oscillator. Set the address mode in [Config.h](Config.h), then click **Verify**.
5. For an existing compatible UART0 bootloader, select **Bootloader → Yes (UART0)**, the correct serial port, and **Upload**. For an ISP-only chip, select **No bootloader**, the matching programmer and **Sketch → Upload Using Programmer**. With MiniCore 3.1.3 the ATmega168 profile allows 16,000 program bytes with its UART0 bootloader or 16,384 without it. Check the size reported by your selected profile.

If Verify reports a target-selection error, check the sketch folder in the error path, the **MiniCore → ATmega168** board and the selected variant. [MiniCore board definitions](https://github.com/MCUdude/MiniCore/blob/master/avr/boards.txt)

## Wiring, address and first test

| Signal | ATmega168 family (MiniCore standard pinout) | Wemos default |
| --- | --- | --- |
| SDA | PC4 / A4 | D2 / GPIO4 |
| SCL | PC5 / A5 | D1 / GPIO5 |
| Ground | GND | GND |

Follow the rig's [bus wiring and voltage guidance](../../README.md#hardware). Use the pins configured on the Wemos if its I²C settings have been changed.

- **One image for multiple chips.** The default `WORKER_SLOT 0` uses the address stored in EEPROM. A blank chip listens at `0x30`. Connect one unassigned worker at a time. On the Wemos serial monitor (115200 baud, newline), send `assign 15` if W15 is free, then `scan`. W15 should respond at `0x1E`.
- **Fixed slot.** Set `WORKER_SLOT` to a free slot from 1 to 36 before uploading. The last two EEPROM bytes, `0x1FE` and `0x1FF`, store the address and its complement. A valid legacy slot in EEPROM byte zero can also be imported in shared-image mode. EEPROM retention during ISP erase depends on EESAVE.
- **On the Wemos.** In **Settings → Mining Settings → Workers**, set **Worker count** to at least the highest assigned slot, enable the slot and save. The dashboard should display the model from the table above and firmware **1.1.0**.
- **Mining check.** In **Local diagnostics**, the rig first checks nonce 50, then repeats nonce 1000. For the latter, divide 1001 by the worker's compute time in seconds to measure H/s. Return to **Mine in pool** after testing. The worker flashes `LED_BUILTIN` twice on startup and once when the Wemos reads a complete solution. Active-low LEDs use `LED_ACTIVE_LOW 1`.

## Arduino CLI

The examples below use a 16 MHz external clock, MiniCore LTO and a UART0 bootloader. Select the command for your chip and use the clock and bootloader options applicable to your board.

~~~sh
arduino-cli core install MiniCore:avr --additional-urls https://mcudude.github.io/MiniCore/package_MCUdude_MiniCore_index.json
arduino-cli board details -b MiniCore:avr:168
~~~

From this sketch directory, for **ATmega168**:

~~~sh
arduino-cli compile --fqbn MiniCore:avr:168:variant=modelNonP,clock=16MHz_external,bootloader=uart0,LTO=Os_flto .
~~~

For **ATmega168P or ATmega168PA**:

~~~sh
arduino-cli compile --fqbn MiniCore:avr:168:variant=modelP,clock=16MHz_external,bootloader=uart0,LTO=Os_flto .
~~~

## PlatformIO

Open the repository root or this sketch directory. In **PlatformIO → Project Tasks**, select **worker168** for an ATmega168 or **worker168p** for an ATmega168P/PA. Select **General → Build** to compile or **Upload** to program through USBasp. The [environment settings](platformio.ini) default to 16 MHz. Match `board_build.f_cpu` to the actual clock.

~~~sh
# ATmega168
pio run -e worker168
pio run -e worker168 -t upload

# ATmega168P or ATmega168PA
pio run -e worker168p
pio run -e worker168p -t upload
~~~

## Engine and protocol

The engine caches the fixed job prefix, uses a 64-byte schedule buffer, and keeps SHA-1 working words in AVR registers during the nonce search. Candidates passing the round-76 filter must match all 160 target bits before the worker reports a solution. Both MiniCore targets (168 and 168P/PA) and both PlatformIO environments compiled to **14,358 bytes of program flash** and **392 bytes of global SRAM**. The median nonce-1000 job took **0.517104 s** for 1,001 candidates (**1,935.8 H/s** in simavr at 16 MHz). With the MiniCore UART0 profile each image leaves 1,642 bytes of program space. See the [benchmark settings](../README.md#program-flash-and-hashrate) and the [physical-board procedure](../README.md#measuring-hs-on-a-physical-worker).

The worker reports its compile-target signature, clock, firmware version and capabilities through the existing 13-byte `GET_DEVICE_INFO` response. Identification and status reads use the TWI interrupt while the main loop searches. [Bus protocol](Bus.h) · [MCU signatures](https://onlinedocs.microchip.com/oxy/GUID-C3FA204F-FF9A-47B3-BFC3-88C86A6E047C-en-US-2/GUID-9962F7AD-84C2-4AB8-ACA4-8AAF009AD788.html)
