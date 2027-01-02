# Worker Firmware

Choose the microcontroller on your board. Each guide covers wiring, slot assignment, and installation with Arduino IDE, Arduino CLI, and PlatformIO. Workers using Hydra I²C protocol v1 can share a bus when each has a unique slot.

<a id="arduino-ide"></a>

The PlatformIO defaults below apply when you open an individual worker folder. From the repository root, specify the environment with `pio run -e <environment>`.

| Worker and build guide | Firmware | Arduino IDE package → target | PlatformIO environment |
| --- | --- | --- | --- |
| [ATmega8 family](ATmega8_Worker_firmware/README.md) | 1.2.0 | MiniCore → ATmega8 | `worker_atmega8_16` by default, [both profiles](ATmega8_Worker_firmware/README.md#platformio) |
| [ATmega168 family](ATmega168_Worker_firmware/README.md) | 1.2.0 | MiniCore → ATmega168 | `worker_atmega168p_16` by default, [all four profiles](ATmega168_Worker_firmware/README.md#platformio) |
| [ATmega328 family](ATmega328P_Worker_firmware/README.md) | 1.3.1 | MiniCore → ATmega328 → 328P / 328PA, or Arduino AVR Boards → Uno R3 / classic Nano | `worker_atmega328p_16` by default, [all nine profiles](ATmega328P_Worker_firmware/README.md#platformio) |
| [LGT8F328P](LGT8F328P_Worker_firmware/README.md) | 1.1.0 | LGT8fx Boards → LGT8F328 → 328P-LQFP32 | `worker_lgt8f328p_32` by default, [both profiles](LGT8F328P_Worker_firmware/README.md#platformio) |
| [ATtiny25 / 45 / 85](ATtiny25-45-85_Worker_firmware/README.md) | 1.0.0 | ATTinyCore → ATtiny25 / 45 / 85 | `worker_attiny85_16` by default, [all six profiles](ATtiny25-45-85_Worker_firmware/README.md#platformio) |

## Program flash and hashrate

### Program Flash

**Build settings.** The reference builds use `WORKER_SLOT 0` and the default watchdog setting for each profile. For the ATmega8, the 16 MHz figures come from Arduino IDE. The 8 MHz figures are estimates. Arduino CLI and PlatformIO produced matching sizes for the ATmega168, ATmega328, and LGT8F328P families. The ATtiny builds use AVR-GCC 7.3.0 with LTO and no bootloader.

The table shows the linked application size and static SRAM before stack use. Profiles with identical memory use share a row. Bootloaders reduce the space available for the application.

| Microcontroller | Clock (MHz) | Firmware | Program flash used (B) | Static SRAM used / total (B) |
| --- | ---: | --- | ---: | ---: |
| ATmega8 / 8A | 16 | 1.2.0 | 7,652 | 425 / 1,024 |
| ATmega8 / 8A | 8 | 1.2.0 | ≈7,652 | 425 / 1,024 |
| ATmega168 / 168A / 168P / 168PA | 16 or 8 | 1.2.0 | 14,782 | 648 / 1,024 |
| ATmega328 / 328A / 328P / 328PA | 16 or 8 | 1.3.1 | 23,812 | 748 / 2,048 |
| ATmega328PB | 16 or 8 | 1.3.1 | 23,888 | 748 / 2,048 |
| LGT8F328P | 32 | 1.1.0 | 25,444 | 835 / 2,048 |
| LGT8F328P | 16 | 1.1.0 | 25,452 | 835 / 2,048 |
| ATtiny25 | 16 or 16.5 | 1.0.0 | 1,988 | 95 / 128 |
| ATtiny45 | 16 | 1.0.0 | 3,946 | 135 / 256 |
| ATtiny45 | 16.5 | 1.0.0 | 3,972 | 135 / 256 |
| ATtiny85 | 16 | 1.0.0 | 8,040 | 372 / 512 |
| ATtiny85 | 16.5 | 1.0.0 | 8,066 | 372 / 512 |

**ATmega8 flash limit.** The [tested 512 B bootloader](ATmega8_Worker_firmware/README.md#performance) starts at `0x1E00`. That leaves 7,680 B for the application and just 28 B free at 16 MHz, even though Arduino IDE reports a 7,808 B limit.

### Performance

**Benchmark method.** The simulated rates use the local diagnostic workload with a target nonce of 1,000. Each run covers 1,001 attempts, including zero. The rate in hashes per second (H/s) equals 1,001 divided by the worker's compute time in seconds. This excludes I²C transfers, idle time, and pool latency. Hardware figures come from separate board tests. A dash means the guide provides no hardware result for that clock.

| Microcontroller | Clock (MHz) | Firmware | Simulated H/s | Hardware H/s |
| --- | ---: | --- | ---: | ---: |
| ATmega8 family | 16 | 1.2.0 | 3,324.7 | — |
| ATmega8 family | 8 | 1.2.0 | 1,653.2 | — |
| ATmega168 family | 16 | 1.2.0 | 4,011.7 | — |
| ATmega168 family | 8 | 1.2.0 | 1,997.6 | — |
| ATmega328 family | 16 | 1.3.1 | 4,157.3 | 4,190–4,215 |
| ATmega328 family | 8 | 1.3.1 | 2,078.6 | — |
| LGT8F328P | 32 | 1.1.0 | 9,359.7 | 9,540.8 |
| LGT8F328P | 16 | 1.1.0 | 4,679.8 | — |
| ATtiny25 | 16 | 1.0.0 | 447.0 | — |
| ATtiny25 | 16.5 | 1.0.0 | 461.1 | — |
| ATtiny45 | 16 | 1.0.0 | 1,815.3 | — |
| ATtiny45 | 16.5 | 1.0.0 | 1,873.1 | — |
| ATtiny85 | 16 | 1.0.0 | 3,332.6 | — |
| ATtiny85 | 16.5 | 1.0.0 | 3,440.1 | — |

- The [ATmega8](ATmega8_Worker_firmware/README.md#performance) reached **3,349.1–3,350.3 H/s** on hardware at an unrecorded clock speed. Its results and the [ATmega168 simulations](ATmega168_Worker_firmware/README.md#performance) predate the I²C fixes in those workers.
- The [LGT8F328P results](LGT8F328P_Worker_firmware/README.md#performance) predate the builds in the memory table. The [ATmega328P hardware range](ATmega328P_Worker_firmware/README.md#performance) comes from one board.
- At 16.5 MHz, the [ATtiny25](ATtiny25-45-85_Worker_firmware/README.md#performance) simulates **461.1 H/s**. Its timer conversion assumes 16 MHz, so the master displays about **447.1 H/s**.

### Measuring H/s on a physical worker

Select **Settings → Mining Settings → Mining → Local diagnostics** and save. This affects the whole rig. On the master's serial monitor at 115200 baud, skip the initial nonce-50 job. Record the median H/s of 30 jobs ending at nonce 1,000 on the same slot, along with the clock and firmware version. Select **Mine in pool** and save to resume mining.

[Project overview](../README.md) · [ESP8266 master](../Master_firmware/ESP8266_Master_firmware/README.md) · [ESP32 master](../Master_firmware/ESP32_Master_firmware/README.md)
