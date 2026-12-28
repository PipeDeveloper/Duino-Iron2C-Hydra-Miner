#pragma once
#include "Config.h"

#ifndef __ASSEMBLER__
#include <stdint.h>
extern "C" uint32_t ducoW[80];
extern "C" volatile uint8_t workerState;
extern "C" void hydraPrepareJobAsm();
extern "C" uint8_t hydraCheckNonceAsm(uint16_t candidate);
#endif
