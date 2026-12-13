#pragma once
#include <stdint.h>
namespace WorkerVersion { constexpr uint8_t major = 1, minor = 2, patch = 0; }
void initWorker();
void serviceWorker();
