#pragma once
#include "Config.h"

#ifndef __ASSEMBLER__
#include <stdint.h>
extern "C" uint32_t ducoW[80];
// The assembly entry points use private register conventions and are
// called only by worker_twi.S. They are not AVR-GCC C/C++ functions.
#endif
