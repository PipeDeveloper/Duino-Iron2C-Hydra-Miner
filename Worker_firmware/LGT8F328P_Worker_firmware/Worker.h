#pragma once
#include "Config.h"

#define FW_MAJOR 1
#define FW_MINOR 1
#define FW_PATCH 0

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

void initWorker();
void serviceWorker();
#endif
