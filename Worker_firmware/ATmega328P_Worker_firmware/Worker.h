#pragma once
#include "Config.h"

#define FW_MAJOR 1
#define FW_MINOR 3
#define FW_PATCH 1

#if FW_MAJOR < 0 || FW_MAJOR > 255 || FW_MINOR < 0 || FW_MINOR > 255 || FW_PATCH < 0 || FW_PATCH > 255
#error "Firmware version components must fit in uint8_t"
#endif

#ifndef __ASSEMBLER__
#include <stdint.h>
#include "Bus.h"
#include "duco_hash.h"

namespace WorkerVersion {
  constexpr uint8_t major = FW_MAJOR, minor = FW_MINOR, patch = FW_PATCH;
}

static_assert(WORKER_SLOT == 0 || Bus::assigned(Bus::addressFor(WORKER_SLOT)),
              "WORKER_SLOT does not map to a valid assigned I2C address");
static_assert(WorkerVersion::major == 1 && WorkerVersion::minor == 3 && WorkerVersion::patch == 1,
              "Unexpected Worker 1.3.1 version tuple");

// Entry declarations for the Arduino sketch wrapper (ATmega328P_Worker_firmware.ino).
// In actual firmware builds, worker_twi.S defines a strong global main() that
// overrides the Arduino core main(), prevents init() from starting Timer0 and
// invokes initWorker() and serviceWorker() directly in an assembly loop.
// Because serviceWorker() dispatches into hydraPrepareJobAsm and hydraMineBatchAsm
// (clobbering AVR-GCC call-saved r2..r17 and owning stopped Timer0 registers
// TCNT0, OCR0A and OCR0B plus GPIOR0..2), these routines are not general-purpose
// C/C++ ABI functions and must not be called alongside an active Timer0 runtime.
extern "C" void initWorker();
extern "C" void serviceWorker();
#endif
