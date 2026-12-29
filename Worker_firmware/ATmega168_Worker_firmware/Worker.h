#pragma once
#include "Config.h"

#define FW_MAJOR 1
#define FW_MINOR 2
#define FW_PATCH 0

#ifndef __ASSEMBLER__
#include <stdint.h>
namespace WorkerVersion {
  constexpr uint8_t major = FW_MAJOR, minor = FW_MINOR, patch = FW_PATCH;
}
extern "C" void initWorker();
extern "C" void serviceWorker();
#endif
