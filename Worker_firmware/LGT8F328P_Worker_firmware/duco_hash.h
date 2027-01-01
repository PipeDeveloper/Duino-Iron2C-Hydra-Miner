#pragma once
#include "Config.h"

#ifndef __ASSEMBLER__
#include <stdint.h>

// Shared 320-byte SHA-1 message block and schedule workspace in .bss.ducoMega328.
// Before hydraPrepareJob() runs, Worker.cpp copies the committed 60-byte job into
// ducoW (40-byte ASCII prefix at bytes 0..39 and 20-byte target digest at bytes 40..59).
extern "C" uint32_t ducoW[80];
static_assert(sizeof(ducoW) == 320, "SHA-1 schedule workspace must be 320 bytes");

// Winning 16-bit nonce (when hydraMineBatch returns 1) or jobLimit (when it returns 2).
extern "C" uint16_t ducoCurCand;

// Standard AVR-GCC C/C++ ABI entry points defined in duco_hash_lgt.S.
// GPIOR0 mirrors Bus::State so hydraMineBatch preempts within one hash if state != Mining.
extern "C" void hydraPrepareJob();
extern "C" uint8_t hydraMineBatch(uint16_t jobLimit);
#endif
