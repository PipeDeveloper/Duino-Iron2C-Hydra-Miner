# AVR worker firmware

Select the sketch for the MCU fitted to the PCB. The ATmega workers listed here speak Hydra I²C protocol v1 and can share a bus. The controller assigns jobs independently to each enabled slot.

| Worker and build guide | Firmware | Arduino IDE selection (MiniCore) | PlatformIO environment |
| --- | --- | --- | --- |
| [ATmega8 / 8A](ATmega8_Worker_firmware/README.md) | 1.2.0 | ATmega8 | `worker_atmega8_16` (alias `worker`) / `worker_atmega8_8` |
| [ATmega168 family](ATmega168_Worker_firmware/README.md) | 1.2.0 | ATmega168 → 168 / 168A or 168P / 168PA | `worker168` / `worker168p` (16 MHz), `worker168_8` / `worker168p_8` (8 MHz) |
| [ATmega328P](ATmega328P_Worker_firmware/README.md) | 1.3.0 | ATmega328 → 328P / 328PA, or Arduino AVR Boards → Arduino Uno for a factory Uno R3 | `worker328p` |

## Program flash and hashrate

**Program flash** is the number of bytes occupied by the compiled application. **Chip flash** is the physical capacity. A bootloader reduces the space available to the sketch. **H/s** is the number of nonce candidates checked per second by one worker.

### ATmega8 hardware measurement

[ATmega8 1.2.0](ATmega8_Worker_firmware/README.md#performance) recorded **3,349.1–3,350.3 H/s** before the I²C and timing corrections. The 16 MHz UART0 build with `WORKER_SLOT 0` used **7,652 / 7,808 B** of program flash in Arduino IDE and **425 / 1,024 B** of global SRAM. The 512 B bootloader leaves 28 B free for the application to grow. The [worker guide](ATmega8_Worker_firmware/README.md#performance) lists simulations for both clock profiles separately.

### ATmega328P hardware measurement

[ATmega328P 1.3.0](ATmega328P_Worker_firmware/README.md#performance) recorded **3,860 H/s**. Arduino IDE reported **29,330 / 30,720 B** of program flash (95%) and **686 / 2,048 B** of global SRAM (33%).

### ATmega168 family 1.2.0

Both variants compiled with Arduino CLI and PlatformIO at both clocks. [The worker guide](ATmega168_Worker_firmware/README.md#performance) separates the compiled sizes from the earlier v3 simulation. Physical measurements are pending.

| Clock | Program flash | Static SRAM | SRAM before stack | Earlier v3 simulation, nonce 1000 |
| --- | ---: | ---: | ---: | ---: |
| 16 MHz external | 14,782 B | 648 B | 376 B | 4,011.7 H/s |
| 8 MHz internal | 14,782 B | 648 B | 376 B | 1,997.6 H/s |

### ATmega8 and ATmega168P simulation results for version 1.1.0

| Release target | Chip flash (bytes) | Program flash used (bytes) | Global SRAM (bytes) | Median compute time (s) | H/s at 16 MHz |
| --- | ---: | ---: | ---: | ---: | ---: |
| ATmega8 1.1.0 | 8,192 | 6,264 | 392 | 1.152152 | **868.8** |
| ATmega168P 1.1.0 | 16,384 | 14,358 | 392 | 0.517104 | **1,935.8** |

**Build settings.** The table uses MiniCore 3.1.3, AVR-GCC 7.3.0, external 16 MHz, LTO enabled and no bootloader. For the ATmega8 and ATmega168 family, selecting the MiniCore UART0 bootloader produced the same application sizes and left 1,544 and 1,642 bytes of usable sketch space, respectively. These results apply to the 1.1.0 builds. The current `worker` environment selects ATmega8 1.2.0 at 16 MHz.

**Benchmark method.** The full worker ran under simavr. The test supplied the same I²C job frames as the master, polled the TWI interrupt handler at approximately 40 ms intervals, requested device identification during each job and verified the result nonce, job ID and response CRC. After a nonce-50 warm-up, the median of three nonce-1000 jobs gives the time for 1,001 candidates. Divide 1,001 by that time in seconds for H/s. These are simulated worker compute rates. Pool and network delays are excluded.

The ATmega168P row uses the P-target build. ATmega168PA shares that build. For an ATmega168, select the separate non-P target in the [family guide](ATmega168_Worker_firmware/README.md#arduino-ide).

## Arduino IDE

1. Extract the project and open the `.ino` inside the selected worker folder. Keep the headers, C++ files and any uppercase `.S` assembly files together.
2. Add the [MiniCore package index](https://mcudude.github.io/MiniCore/package_MCUdude_MiniCore_index.json) to **Preferences → Additional Boards Manager URLs**, then install **MiniCore 3.1.3** in Boards Manager. For a factory Uno R3, install **Arduino AVR Boards** instead.
3. Select the board and variant from the table. With MiniCore, select the physical clock, enable LTO, and choose the bootloader option that matches your upload method. In the selected sketch folder, edit `Config.h`. Keep `#define WORKER_SLOT 0` for a shared image with EEPROM assignment, or replace `0` with a unique slot from 1 to 36 before compiling.
4. Click **Verify** to compile. Record the bytes in **Sketch uses … bytes of program storage space**. To upload through an existing bootloader select the serial port and click **Upload**. For ISP select your programmer and **Sketch → Upload Using Programmer**.

## Arduino CLI

Each worker guide provides the board identifier, clock options, compile command and upload command for its supported profiles. Run the commands from the selected sketch folder.

- [ATmega8 / 8A — external 16 MHz UART or internal 8 MHz ISP](ATmega8_Worker_firmware/README.md#arduino-cli)
- [ATmega168 family — non-P and P/PA variants](ATmega168_Worker_firmware/README.md#arduino-cli)
- [ATmega328P — MiniCore ISP or an Arduino Uno R3](ATmega328P_Worker_firmware/README.md#arduino-cli)

## PlatformIO

Open the **repository root** or one **individual sketch directory**. This overview directory groups the sketches. In VS Code select **PlatformIO → Project Tasks → target environment → General → Build**. Run **Upload** with the target connected. The ATmega profiles use USBasp. Choose `worker_atmega8_8` for the ATmega8 internal 8 MHz oscillator. Use `worker168_8` for the ATmega168 / 168A or `worker168p_8` for the ATmega168P / 168PA at 8 MHz. The remaining profiles use 16 MHz. Check the clock against the actual AVR before uploading.

For example, from the repository root, compile and upload an ATmega168P/PA with:

~~~sh
pio run -e worker168p
pio run -e worker168p -t upload
~~~

Use the matching environment from the table for other MCUs. Read **Flash: … (used … bytes …)** in the build summary. Record the used bytes, environment, clock and toolchain when comparing results across platforms.

## Measuring H/s on a physical worker

1. Assign a unique slot, check the detected model and firmware on the dashboard, and select **Settings → Mining Settings → Mining → Local diagnostics**. Save the settings. This changes the operating mode for the entire rig.
2. On the master's 115200-baud serial monitor, skip the initial nonce-50 job. For the same slot, record the `H/s` field for 30 completed nonce-1000 jobs. The rate includes nonce zero: **1,001 / AVR compute time in seconds**. The cycle time includes additional waiting.
3. Report the median H/s, the actual clock and the firmware version. Compare chips using the same vector and bus configuration. To resume pool jobs, select **Mine in pool** and save.

[Project overview](../README.md) · [Master build and setup](../Master_firmware/ESP8266_Master_firmware/README.md)
