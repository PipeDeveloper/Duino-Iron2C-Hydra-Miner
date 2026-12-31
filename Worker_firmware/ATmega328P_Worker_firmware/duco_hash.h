#pragma once
#include "Config.h"

#ifndef __ASSEMBLER__
#include <stdint.h>

// Shared 320-byte SHA-1 message block and schedule workspace in .bss.ducoMega328.
// Before hydraPrepareJobAsm runs, worker_twi.S copies the committed 60-byte job
// into ducoW (40-byte ASCII prefix at bytes 0..39 and 20-byte target digest at
// bytes 40..59). During mining, ducoW holds the 80-word schedule W[0..79].
extern "C" uint32_t ducoW[80];
static_assert(sizeof(ducoW) == 320, "SHA-1 schedule workspace must be 320 bytes");

// hydraPrepareJobAsm and hydraMineBatchAsm (defined in duco_hash_mega328.S)
// are private to worker_twi.S and intentionally omitted from C/C++ declarations.
// They use a custom non-ABI register convention:
//   - Entry requires r1 == 0; every MUL sequence restores r1 == 0 before use/exit.
//   - Only r28:r29 (Y) and r1 are preserved; r0, r2..r17 (AVR-GCC call-saved),
//     r18..r27, r30:r31 (Z) and SREG are clobbered.
//   - hydraMineBatchAsm takes jobLimit (0..65500) in r25:r24 and returns status
//     in r22 (0 = slice finished or preempted, 1 = nonce in r25:r24, 2 = exhausted).
//   - Stopped Timer0 registers TCNT0 (0x26) and OCR0B (0x28) are owned privately
//     by the engine; OCR0A (0x27) belongs to worker_twi.S and GPIOR0 (0x1E) is
//     polled read-only to detect preemption.
#endif
