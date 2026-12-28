#pragma once
#include <stdint.h>
#include "Profile.h"

namespace WorkerVersion {
  constexpr uint8_t major = FW_MAJOR, minor = FW_MINOR, patch = FW_PATCH;
}

extern "C" void initWorker();
extern "C" void serviceWorker();
