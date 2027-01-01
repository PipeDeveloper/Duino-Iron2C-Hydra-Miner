/* LGT8F328P (LGT8XM) / AVR5 SHA-1 mining engine for Hydra I2C v1.
 *
 * Architecture:
 *   - 6-bit Round 70 reverse target cone (64-byte-aligned ducoDecTail) and compact Stage B,
 *     skipping Rounds 71..75 and W[70..75] updates on ~15/16 of candidates.
 *   - Carry-free Round 11..13 collapse (ducoDec5Fast) for 5-digit decades and
 *     Round 11..12 collapse (ducoDecLe4Fast) for 1..4-digit decades.
 *   - Algebraically deduplicated dual-pointer (Y, Z) W[16..69] schedule patchers.
 *   - LGT8XM 1-cycle data-mapped Flash reads (0x4000) and 1-cycle hardware MUL,
 *     with automatic AVR5 LPM fallback for simavr_check.
 *   - 1D Serpentine Gray decade traversal (160 nonces per slice + canonical <9 tail).
 *
 * Standard AVR-GCC C/C++ ABI:
 *   - hydraPrepareJob() and hydraMineBatch(uint16_t jobLimit) preserve r2..r17, r28:r29
 *     and r1 == 0.
 *   - GPIOR1 (0x2A) holds active unit digit u (0..9), GPIOR2 (0x2B) holds decimal suffix
 *     length L (bits 0..2) and carry-free fast-path flag (bit 7), both backed up in .bss
 *     between slices. GPIOR0 (0x1E) mirrors Bus::State for single-hash preemption. */
#include <avr/io.h>
#include "Worker.h"

#if HYDRA_LGT_TARGET
  #define LGT_FLASH_OFF 0x4000
#else
  #define LGT_FLASH_OFF 0
#endif

#define ST_MINING   3
#define HIT_MARKER  0x7F

.section .bss.ducoMega328,"aw",@nobits
    .balign 64
/* 64-byte aligned per-decade tail lookup table (40 B = 10 * [w70_0, x75_main, width_or_split, e77_0]).
 * Because lo8(ducoDecTail) lies in {0x00, 0x40, 0x80, 0xC0}, adding 4*u (0..36) stays within
 * the same 256-byte SRAM page and requires no high-byte carry propagation. */
ducoDecTail:
    .skip 40
    .balign 4
/* Shared 320-byte message schedule W[0..79] (also stages prefix+digest at +0..59 on job load). */
.global ducoW
ducoW:
    .skip 320
/* Invariant SHA-1 state at the exit of round 10 across the entire job (20 B). */
ducoR10Base:
    .skip 20
/* Decade-start round-11 state for L <= 4 boundary fallback (20 B). */
ducoActiveBase:
    .skip 20
/* Pre-folded W[t] + K_t words invariant across a 5-digit decade: t in {18,21,24,26,29,32} (24 B). */
ducoDecadeWK:
    .skip 24
/* Reverse-subtracted target digest state [ROL2(E80), D80, C80, ROR2(B80), A80] (20 B). */
ducoTargetState:
    .skip 20
/* L == 5 carry-boundary fallback workspace (27 B):
 *   +0..3: r14Const, +4..7: r13Const, +8..11: a13Base, +12..15: c14Base, +16..19: c13,
 *   +20: a12Hi, +21: c13XorD13Hi, +22: d13Hi, +23..26: r15Const. */
ducoDec5Base:
    .skip 27
/* L == 5 carry-free collapsed rounds 11..13 workspace (26 B):
 *   +0..3: r14FastBase, +4..7: r13Const, +8..11: a13Base, +12..15: c14Base,
 *   +16..19: r15Const, +20: a12Hi, +21: c13XorD13_3, +22: d13_3,
 *   +23: c14XorC13_0, +24: c13_0, +25: c13_3. */
ducoDec5Fast:
    .skip 26
/* L <= 4 carry-free collapsed workspace (26 B):
 *   For L == 3, 4 (rounds 11 and 12 collapsed, ducoLe4Mode = 3 or 4):
 *     +0..3  : c12PlusK0    (C12 + K0, pre-absorbing round-13 K0)
 *     +4..7  : e13FastBase  (D12 + K0 + invariant Ch12 byte terms)
 *     +8..11 : a13Base      (r10..13)
 *     +12..15: a12Base      (r14..17)
 *     +16..19: c13Base      (r18..21)
 *     +20    : a11ByteK
 *     +21    : c12XorD12K
 *     +22    : d12K
 *     +23    : ch12XorConst (c13_1^c12_1 for L=4; c13_2^c12_2 for L=3)
 *     +24    : ch12DConst1  (c12_1 for L=4; c12_2 for L=3)
 *     +25    : ch12DConst0  (c12_0 for L=4; c12_1 for L=3)
 *   For L == 1, 2 (round 11 collapsed, ducoLe4Mode = 1 or 2):
 *     +0..3  : c12          (raw C12)
 *     +4..7  : e13BaseK0    (D12 + K0) */
ducoDecLe4Fast:
    .skip 26
ducoLe4Mode:
    .skip 1
ducoNegKW15Lo:
    .skip 1
/* Reverse round 75..79 constants (+0..7), live tail schedule bytes (+8..14) and scratch e77 (+15). */
ducoTailBlk:
    .skip 17
.global ducoCurCand
ducoCurCand:
    .skip 2
ducoJobLim:
    .skip 2
ducoDecLeft:
    .skip 1
ducoRegU:
    .skip 1
ducoRegLen:
    .skip 1


.section .text.ducoMega328,"ax",@progbits
    .balign 2

.Lsha1_iv_rev:
    .long 0xc3d2e1f0
    .long 0x10325476
    .long 0x98badcfe
    .long 0xefcdab89
    .long 0x67452301

.Ltail7_flash:
    .byte 0x88, 0x01, 0x89, 0x51, 0xc9, 0x10, 0x00
    .byte 0x11, 0x02, 0x12, 0xa2, 0x93, 0x20, 0x00
    .byte 0x23, 0x04, 0x24, 0x45, 0x26, 0x40, 0x00
    .byte 0x46, 0x08, 0x48, 0x8a, 0x4c, 0x80, 0x00
    .byte 0x99, 0x03, 0x9b, 0xf3, 0x5a, 0x30, 0x00
    .byte 0xba, 0x07, 0xbf, 0xb6, 0x7c, 0x70, 0x00
    .byte 0xfc, 0x0f, 0xf7, 0x3c, 0x30, 0xf0, 0x00
    .byte 0xce, 0x09, 0xc1, 0xdb, 0x85, 0x90, 0x00
    .byte 0x00, 0x14, 0x00, 0x04, 0x29, 0x01, 0x10
    .byte 0x01, 0x28, 0x01, 0x08, 0x53, 0x02, 0x20
    .byte 0x02, 0x50, 0x02, 0x11, 0xa7, 0x04, 0x40
    .byte 0x04, 0xa0, 0x04, 0x22, 0x4e, 0x08, 0x80
    .byte 0x01, 0x3c, 0x01, 0x0c, 0x7a, 0x03, 0x30
    .byte 0x03, 0x6c, 0x03, 0x1d, 0xdd, 0x07, 0x70
    .byte 0x07, 0xcc, 0x07, 0x3f, 0x93, 0x0f, 0xf0
    .byte 0x04, 0xb4, 0x04, 0x26, 0x67, 0x09, 0x90
    .byte 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x01
    .byte 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x02
    .byte 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x04
    .byte 0x00, 0x00, 0x00, 0x00, 0x01, 0x00, 0x08
    .byte 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x03
    .byte 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x07
    .byte 0x00, 0x00, 0x00, 0x00, 0x01, 0x00, 0x0f
    .byte 0x00, 0x00, 0x00, 0x00, 0x01, 0x00, 0x09
    .byte 0xc0, 0x00, 0x00, 0x40, 0x80, 0x00, 0x00
    .byte 0x80, 0x00, 0x00, 0x80, 0x00, 0x00, 0x00
    .byte 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00
    .byte 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00
    .byte 0x40, 0x00, 0x00, 0xc0, 0x80, 0x00, 0x00
    .byte 0x40, 0x00, 0x00, 0xc0, 0x80, 0x00, 0x00
    .byte 0x40, 0x00, 0x00, 0xc0, 0x80, 0x00, 0x00
    .byte 0xc0, 0x00, 0x00, 0x40, 0x80, 0x00, 0x00
    .byte 0x10, 0x69, 0x01, 0x89, 0x51, 0xc9, 0x80
    .byte 0x20, 0xd3, 0x02, 0x12, 0xa2, 0x93, 0x00
    .byte 0x40, 0xa7, 0x04, 0x24, 0x45, 0x26, 0x00
    .byte 0x80, 0x4f, 0x08, 0x48, 0x8a, 0x4c, 0x00
    .byte 0x30, 0xba, 0x03, 0x9b, 0xf3, 0x5a, 0x80
    .byte 0x70, 0x1d, 0x07, 0xbf, 0xb6, 0x7c, 0x80
    .byte 0xf0, 0x52, 0x0f, 0xf7, 0x3c, 0x30, 0x80
    .byte 0x90, 0x26, 0x09, 0xc1, 0xdb, 0x85, 0x80
.Lgray5_fwd_flash:
    .byte 0x00, 0x80, 0x4f, 0x08, 0x48, 0x8a, 0x4c, 0x00
    .byte 0x20, 0x10, 0x69, 0x01, 0x89, 0x51, 0xc9, 0x80
    .byte 0x24, 0x80, 0x4f, 0x08, 0x48, 0x8a, 0x4c, 0x00
    .byte 0x04, 0x20, 0xd3, 0x02, 0x12, 0xa2, 0x93, 0x00
    .byte 0x0c, 0x10, 0x69, 0x01, 0x89, 0x51, 0xc9, 0x80
    .byte 0x08, 0x40, 0xa7, 0x04, 0x24, 0x45, 0x26, 0x00
    .byte 0x18, 0x10, 0x69, 0x01, 0x89, 0x51, 0xc9, 0x80
    .byte 0x1c, 0x20, 0xd3, 0x02, 0x12, 0xa2, 0x93, 0x00
    .byte 0x14, 0x10, 0x69, 0x01, 0x89, 0x51, 0xc9, 0x80
    .byte 0x10
.Lgray5_rev_flash:
    .byte 0x10, 0x10, 0x69, 0x01, 0x89, 0x51, 0xc9, 0x80
    .byte 0x14, 0x20, 0xd3, 0x02, 0x12, 0xa2, 0x93, 0x00
    .byte 0x1c, 0x10, 0x69, 0x01, 0x89, 0x51, 0xc9, 0x80
    .byte 0x18, 0x40, 0xa7, 0x04, 0x24, 0x45, 0x26, 0x00
    .byte 0x08, 0x10, 0x69, 0x01, 0x89, 0x51, 0xc9, 0x80
    .byte 0x0c, 0x20, 0xd3, 0x02, 0x12, 0xa2, 0x93, 0x00
    .byte 0x04, 0x80, 0x4f, 0x08, 0x48, 0x8a, 0x4c, 0x00
    .byte 0x24, 0x10, 0x69, 0x01, 0x89, 0x51, 0xc9, 0x80
    .byte 0x20, 0x80, 0x4f, 0x08, 0x48, 0x8a, 0x4c, 0x00
    .byte 0x00
    .balign 2

.macro flash_ld_z reg
#if HYDRA_LGT_TARGET
    ld   \reg, Z+
#else
    lpm  \reg, Z+
#endif
.endm

.macro ror2_328 w
    mov r0, \w
    .rept 2
        lsr r0
        ror \w+3
        ror \w+2
        ror \w+1
        ror \w
    .endr
.endm

.macro rot_a_add_e328 a, e
    ror2_328 \a
    movw r22, \a
    movw r24, \a+2
    lsr  r0
    ror  r25
    ror  r24
    ror  r23
    ror  r22
    add  \e,   r25
    adc  \e+1, r22
    adc  \e+2, r23
    adc  \e+3, r24
.endm

.macro load_w_add328 e
    ld   r0, Z+
    add  \e, r0
    ld   r0, Z+
    adc  \e+1, r0
    ld   r0, Z+
    adc  \e+2, r0
    ld   r0, Z+
    adc  \e+3, r0
.endm

.macro load_wy_add328 e
    ld   r0, Y+
    add  \e, r0
    ld   r0, Y+
    adc  \e+1, r0
    ld   r0, Y+
    adc  \e+2, r0
    ld   r0, Y+
    adc  \e+3, r0
.endm

.macro load_wz_disp_add328 e, disp
    ldd  r0, Z+(\disp)+0
    add  \e, r0
    ldd  r0, Z+(\disp)+1
    adc  \e+1, r0
    ldd  r0, Z+(\disp)+2
    adc  \e+2, r0
    ldd  r0, Z+(\disp)+3
    adc  \e+3, r0
.endm

.macro ch_add328 b, c, d, accum, add_k0=1
    movw r22, \c
    movw r24, \c+2
    .irp i,0,1,2,3
        eor 22+\i, \d+\i
        and 22+\i, \b+\i
        eor 22+\i, \d+\i
    .endr
    .if (\add_k0) == 1
        subi r22, lo8(-0x5a827999)
        sbci r23, hi8(-0x5a827999)
        sbci r24, hlo8(-0x5a827999)
        sbci r25, hhi8(-0x5a827999)
    .elseif (\add_k0) == 2
        lds  r0, ducoNegKW15Lo
        sub  r22, r0
        sbci r23, 0x85
        sbci r24, hlo8(-0x5a827999)
        sbci r25, hhi8(-0x5a827999)
    .endif
    add  \accum,   r22
    adc  \accum+1, r23
    adc  \accum+2, r24
    adc  \accum+3, r25
.endm

.macro par_nok_add328 b, c, d, accum
    movw r22, \b
    movw r24, \b+2
    .irp i,0,1,2,3
        eor 22+\i, \c+\i
        eor 22+\i, \d+\i
    .endr
    add  \accum,   r22
    adc  \accum+1, r23
    adc  \accum+2, r24
    adc  \accum+3, r25
.endm

.macro par_k_add328 b, c, d, accum, kconst
    movw r22, \b
    movw r24, \b+2
    .irp i,0,1,2,3
        eor 22+\i, \c+\i
        eor 22+\i, \d+\i
    .endr
    subi r22, lo8(-(\kconst))
    sbci r23, hi8(-(\kconst))
    sbci r24, hlo8(-(\kconst))
    sbci r25, hhi8(-(\kconst))
    add  \accum,   r22
    adc  \accum+1, r23
    adc  \accum+2, r24
    adc  \accum+3, r25
.endm

.macro maj_k2_add328 b, c, d, accum
    movw r22, \b
    movw r24, \b+2
    movw r26, \b
    movw r28, \b+2
    .irp i,0,1,2,3
        or  22+\i, \c+\i
        and 22+\i, \d+\i
        and 26+\i, \c+\i
        or  22+\i, 26+\i
    .endr
    subi r22, lo8(-0x8f1bbcdc)
    sbci r23, hi8(-0x8f1bbcdc)
    sbci r24, hlo8(-0x8f1bbcdc)
    sbci r25, hhi8(-0x8f1bbcdc)
    add  \accum,   r22
    adc  \accum+1, r23
    adc  \accum+2, r24
    adc  \accum+3, r25
.endm

.macro par_step328 kconst, a, b, c, d, e
    load_w_add328 \e
    par_k_add328 \a, \b, \c, \d, \kconst
    rot_a_add_e328 \a, \e
.endm

.macro maj_step328 a, b, c, d, e
    load_w_add328 \e
    maj_k2_add328 \a, \b, \c, \d
    rot_a_add_e328 \a, \e
.endm

.macro five_par328 kconst
    par_step328 \kconst,  2,  6, 10, 14, 18
    par_step328 \kconst, 18,  2,  6, 10, 14
    par_step328 \kconst, 14, 18,  2,  6, 10
    par_step328 \kconst, 10, 14, 18,  2,  6
    par_step328 \kconst,  6, 10, 14, 18,  2
.endm

.macro five_maj328
    maj_step328  2,  6, 10, 14, 18
    maj_step328 18,  2,  6, 10, 14
    maj_step328 14, 18,  2,  6, 10
    maj_step328 10, 14, 18,  2,  6
    maj_step328  6, 10, 14, 18,  2
.endm

.macro fold_z_k disp, kconst
    ldd  r22, Z+(\disp)+0
    ldd  r23, Z+(\disp)+1
    ldd  r24, Z+(\disp)+2
    ldd  r25, Z+(\disp)+3
    subi r22, lo8(-(\kconst))
    sbci r23, hi8(-(\kconst))
    sbci r24, hlo8(-(\kconst))
    sbci r25, hhi8(-(\kconst))
    std  Z+(\disp)+0, r22
    std  Z+(\disp)+1, r23
    std  Z+(\disp)+2, r24
    std  Z+(\disp)+3, r25
.endm

.macro copy_fold_z_to_y disp, kconst
    ldd  r22, Z+(\disp)+0
    ldd  r23, Z+(\disp)+1
    ldd  r24, Z+(\disp)+2
    ldd  r25, Z+(\disp)+3
    subi r22, lo8(-(\kconst))
    sbci r23, hi8(-(\kconst))
    sbci r24, hlo8(-(\kconst))
    sbci r25, hhi8(-(\kconst))
    st   Y+,  r22
    st   Y+,  r23
    st   Y+,  r24
    st   Y+,  r25
.endm

/* Both .Leval_d5_cand and next_patch lie within 2-byte rcall range of .Ldec_len5. */
.macro dec5_step digit, next_patch=0, is_last=0
    ldi   r25, \digit
    rcall .Leval_d5_cand
    breq  .Lcont5_\@
    rjmp  .Ldec_stopped
.Lcont5_\@:
    .if !(\is_last)
        rcall \next_patch
    .endif
.endm

.macro dec4_step digit, next_step=0, is_last=0
    ldi   r25, \digit
    rcall .Leval_le4_cand
    breq  .Lcont4_\@
    rjmp  .Ldec_stopped
.Lcont4_\@:
    .if !(\is_last)
        call  \next_step
    .endif
.endm

.macro dec3_step digit, next_patch=0, is_last=0
    ldi   r25, \digit
    rcall .Leval_le4_cand
    breq  .Lcont3_\@
    rjmp  .Ldec_stopped
.Lcont3_\@:
    .if !(\is_last)
        call  \next_patch
    .endif
.endm

.macro dec12_step digit, delta_bit=0, is_last=0
    ldi   r25, \digit
    rcall .Leval_le4_cand
    breq  .Lcont12_\@
    rjmp  .Ldec_stopped
.Lcont12_\@:
    .if !(\is_last)
        ldi   r22, \delta_bit
        call  .Lstep12_units_delta
    .endif
.endm

/* --------------------------------------------------------------------------
 * void hydraPrepareJob(void)  [AVR-GCC C/C++ ABI]
 * Input : ducoW+0..39 = 40-byte ASCII prefix, ducoW+40..59 = 20-byte target digest.
 * Clobbers: r0, r18..r27, r30:r31, SREG, GPIOR1, GPIOR2.
 * Preserves: r1 (= 0), r2..r17, r28:r29.
 * -------------------------------------------------------------------------- */
    .balign 2
.global hydraPrepareJob
.type hydraPrepareJob,@function
hydraPrepareJob:
    push r28
    push r29
    .irp reg,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17
        push r\reg
    .endr

    ldi  r26, lo8(ducoW)
    ldi  r27, hi8(ducoW)
    ldi  r22, 15
1:  ld   r18, X+
    ld   r19, X+
    ld   r20, X+
    ld   r21, X
    sbiw r26, 3
    st   X+, r21
    st   X+, r20
    st   X+, r19
    st   X+, r18
    dec  r22
    brne 1b

    ldi  r30, lo8(.Lsha1_iv_rev + LGT_FLASH_OFF)
    ldi  r31, hi8(.Lsha1_iv_rev + LGT_FLASH_OFF)
    ldi  r28, lo8(ducoTargetState)
    ldi  r29, hi8(ducoTargetState)
    ldi  r18, 5
.Lprep_tloop:
    sbiw r26, 4
    ld   r22, X+
    flash_ld_z r0
    sub  r22, r0
    ld   r23, X+
    flash_ld_z r0
    sbc  r23, r0
    ld   r24, X+
    flash_ld_z r0
    sbc  r24, r0
    ld   r25, X+
    flash_ld_z r0
    sbc  r25, r0
    sbiw r26, 4

    cpi  r18, 5
    brne 2f
    ldi  r19, 2
3:  lsl  r22
    rol  r23
    rol  r24
    rol  r25
    adc  r22, r1
    dec  r19
    brne 3b
2:  cpi  r18, 2
    brne 4f
    ror2_328 22
4:  st   Y+, r22
    st   Y+, r23
    st   Y+, r24
    st   Y+, r25
    dec  r18
    breq 5f
    rjmp .Lprep_tloop
5:

    ldi  r30, lo8(ducoTargetState)
    ldi  r31, hi8(ducoTargetState)
    ldi  r28, lo8(ducoTailBlk)
    ldi  r29, hi8(ducoTailBlk)

    ldd  r2, Z+0
    ldd  r3, Z+1
    ldd  r4, Z+2
    ldd  r5, Z+3
    ror2_328 2

    ldd  r6, Z+8
    ldd  r7, Z+9
    ldd  r8, Z+10
    ldd  r9, Z+11
    ldi  r18, 2
1:  lsl  r6
    rol  r7
    rol  r8
    rol  r9
    adc  r6, r1
    dec  r18
    brne 1b

    ldd  r10, Z+4
    ldd  r11, Z+5
    ldd  r12, Z+6
    ldd  r13, Z+7
    movw r14, r6
    movw r16, r8
    .irp i,0,1,2,3
        eor 14+\i, 10+\i
        eor 14+\i, 2+\i
    .endr

    ldd  r22, Z+12
    ldd  r23, Z+13
    ldd  r24, Z+14
    ldd  r25, Z+15
    mov  r0,  r25
    lsr  r0
    ror  r24
    ror  r23
    ror  r22
    ror  r25

    ldd  r18, Z+16
    ldd  r19, Z+17
    ldd  r20, Z+18
    ldd  r21, Z+19
    sub  r18, r25
    sbc  r19, r22
    sbc  r20, r23
    sbc  r21, r24
    sub  r18, r14
    sbc  r19, r15
    sbc  r20, r16
    sbc  r21, r17
    subi r18, lo8(0xca62c1d6)
    sbci r19, hi8(0xca62c1d6)
    sbci r20, hlo8(0xca62c1d6)
    sbci r21, hhi8(0xca62c1d6)
    std  Y+0, r18
    std  Y+1, r21

    ldi  r16, 4
    mul  r10, r16
    mov  r19, r0
    mul  r13, r16
    or   r19, r1
    ldd  r22, Z+12
    ldd  r23, Z+15
    mul  r22, r16
    mov  r21, r0
    mul  r23, r16
    or   r21, r1

    mov  r24, r19
    eor  r24, r2
    std  Y+2, r24

    ldi  r16, 128
    ldd  r22, Z+8
    ldd  r23, Z+11
    mul  r22, r16
    mov  r24, r0
    mul  r23, r16
    or   r24, r1
    mov  r25, r21
    sub  r25, r24
    subi r25, 0xD6
    std  Y+3, r25

    ldd  r24, Z+0
    std  Y+4, r24
    mov  r25, r24
    subi r25, 0xD6
    std  Y+7, r25

    mul  r10, r16
    mov  r24, r0
    mul  r13, r16
    or   r24, r1
    mov  r25, r6
    sub  r25, r24
    subi r25, 0xD6
    std  Y+5, r25

    ldi  r16, 32
    ldd  r22, Z+0
    ldd  r23, Z+3
    mul  r22, r16
    mov  r24, r0
    mul  r23, r16
    or   r24, r1
    clr  r1
    mov  r25, r19
    sub  r25, r24
    subi r25, 0xD6
    std  Y+6, r25

    ldi  r30, lo8(.Lsha1_iv_rev + LGT_FLASH_OFF)
    ldi  r31, hi8(.Lsha1_iv_rev + LGT_FLASH_OFF)
    ldi  r26, 2
    clr  r27
1:  flash_ld_z r0
    st   X+, r0
    cpi  r26, 22
    brne 1b

    ldi  r30, lo8(ducoW)
    ldi  r31, hi8(ducoW)
    ldi  r28, 10
.Lprep_r0_9:
    load_w_add328 2
    ch_add328 14, 10, 6, 2, 1
    movw r22, 18
    movw r24, 20
    ror2_328 22
    lsr  r0
    ror  r25
    ror  r24
    ror  r23
    ror  r22
    add  r2, r25
    adc  r3, r22
    adc  r4, r23
    adc  r5, r24
    ror2_328 14
    movw r22, r2
    movw r24, r4
    movw r2,  r6
    movw r4,  r8
    movw r6,  r10
    movw r8,  r12
    movw r10, r14
    movw r12, r16
    movw r14, r18
    movw r16, r20
    movw r18, r22
    movw r20, r24
    dec  r28
    breq 2f
    rjmp .Lprep_r0_9
2:
    ch_add328 14, 10, 6, 2, 1
    ror2_328 14
    ch_add328 18, 14, 10, 6, 1
    rot_a_add_e328 18, 2
    movw r22, 10
    movw r24, 12
    subi r22, lo8(-0x5a827999)
    sbci r23, hi8(-0x5a827999)
    sbci r24, hlo8(-0x5a827999)
    sbci r25, hhi8(-0x5a827999)

    ldi  r28, lo8(ducoR10Base)
    ldi  r29, hi8(ducoR10Base)
    .irp reg,18,19,20,21, 14,15,16,17, 22,23,24,25, 6,7,8,9, 2,3,4,5
        st Y+, r\reg
    .endr

    movw r22, 18
    movw r24, 20
    sts  ducoDec5Base + 22, r25
    sts  ducoDec5Fast + 22, r25
    subi r22, lo8(-0x5a827999)
    sbci r23, hi8(-0x5a827999)
    sbci r24, hlo8(-0x5a827999)
    sbci r25, hhi8(-0x5a827999)
    sts  ducoDec5Base + 0, r22
    sts  ducoDec5Base + 1, r23
    sts  ducoDec5Base + 2, r24
    sts  ducoDec5Base + 3, r25

    ldi  r26, lo8(ducoW + 40)
    ldi  r27, hi8(ducoW + 40)
    ldi  r22, 24
3:  st   X+, r1
    dec  r22
    brne 3b

    ldi  r18, 0x80
    sts  ducoW + 42, r18
    ldi  r18, '0'
    sts  ducoW + 43, r18
    out  _SFR_IO_ADDR(GPIOR1), r1
    ldi  r18, 1
    out  _SFR_IO_ADDR(GPIOR2), r18
    ldi  r18, 0x48
    sts  ducoW + 60, r18
    ldi  r18, 0x01
    sts  ducoW + 61, r18
    sts  ducoCurCand + 0, r1
    sts  ducoCurCand + 1, r1

    ldi  r30, lo8(ducoR10Base)
    ldi  r31, hi8(ducoR10Base)
    ldi  r26, lo8(ducoActiveBase)
    ldi  r27, hi8(ducoActiveBase)
    ldi  r18, 16
4:  ld   r0, Z+
    st   X+, r0
    dec  r18
    brne 4b

    ldi  r18, lo8(-(0x5a827999 + 0x0148))
    sts  ducoNegKW15Lo, r18

    call .Lexpand64_and_fold
    call .Lrefresh_decade_base

    in   r18, _SFR_IO_ADDR(GPIOR1)
    sts  ducoRegU, r18
    in   r18, _SFR_IO_ADDR(GPIOR2)
    sts  ducoRegLen, r18
    .irp reg,17,16,15,14,13,12,11,10,9,8,7,6,5,4,3,2
        pop r\reg
    .endr
    pop  r29
    pop  r28
    ret
.size hydraPrepareJob, .-hydraPrepareJob

/* Position-0 (ten-thousands / leading-digit) single-bit schedule patchers (.Lpatch0_1..8)
 * reusing .Lpatch5_*_body shifted by -4 bytes (-1 word) plus the two non-zero bytes of W[69],
 * followed by five-digit unit-step patchers (.Lpatch5_1..8) placed immediately before
 * hydraMineBatch so .Ldec_len5 reaches both .Lpatch5_* and .Leval_d5_cand via rcall. */
.Lpatch0_1:
    ldi  r28, lo8(ducoW + 68)
    ldi  r29, hi8(ducoW + 68)
    ldi  r30, lo8(ducoW + 132)
    ldi  r31, hi8(ducoW + 132)
    rcall .Lpatch5_1_body
    adiw r30, 63
    ldd  r0, Z+1
    ldi  r16, 0x10
    eor  r0, r16
    std  Z+1, r0
    ldd  r0, Z+2
    ldi  r16, 0x05
    eor  r0, r16
    std  Z+2, r0
    ret

.Lpatch0_2:
    ldi  r28, lo8(ducoW + 68)
    ldi  r29, hi8(ducoW + 68)
    ldi  r30, lo8(ducoW + 132)
    ldi  r31, hi8(ducoW + 132)
    rcall .Lpatch5_2_body
    adiw r30, 63
    ldd  r0, Z+1
    ldi  r16, 0x20
    eor  r0, r16
    std  Z+1, r0
    ldd  r0, Z+2
    ldi  r16, 0x0a
    eor  r0, r16
    std  Z+2, r0
    ret

.Lpatch0_4:
    ldi  r28, lo8(ducoW + 68)
    ldi  r29, hi8(ducoW + 68)
    ldi  r30, lo8(ducoW + 132)
    ldi  r31, hi8(ducoW + 132)
    rcall .Lpatch5_4_body
    adiw r30, 63
    ldd  r0, Z+1
    ldi  r16, 0x40
    eor  r0, r16
    std  Z+1, r0
    ldd  r0, Z+2
    ldi  r16, 0x14
    eor  r0, r16
    std  Z+2, r0
    ret

.Lpatch0_8:
    ldi  r28, lo8(ducoW + 68)
    ldi  r29, hi8(ducoW + 68)
    ldi  r30, lo8(ducoW + 132)
    ldi  r31, hi8(ducoW + 132)
    rcall .Lpatch5_8_body
    adiw r30, 63
    ldd  r0, Z+1
    ldi  r16, 0x80
    eor  r0, r16
    std  Z+1, r0
    ldd  r0, Z+2
    ldi  r16, 0x28
    eor  r0, r16
    std  Z+2, r0
    ret

.Lpatch5_1:
    ldi  r28, lo8(ducoW + 72)
    ldi  r29, hi8(ducoW + 72)
    ldi  r30, lo8(ducoW + 136)
    ldi  r31, hi8(ducoW + 136)
.Lpatch5_1_body:
    ldi  r16, 0x05
    ldd  r0, Z+48
    eor  r0, r16
    std  Z+48, r0
    ldi  r17, 0x0a
    ldd  r0, Y+31
    eor  r0, r17
    std  Y+31, r0
    ldd  r0, Z+60
    eor  r0, r17
    std  Z+60, r0
    ldi  r18, 0x18
    ldd  r0, Y+63
    eor  r0, r18
    std  Y+63, r0
    ldi  r19, 0x28
    ldd  r0, Y+55
    eor  r0, r19
    std  Y+55, r0
    ldi  r20, 0xa0
    ldd  r0, Z+15
    eor  r0, r20
    std  Z+15, r0
    ldi  r21, 0x01
    ldd  r0, Z+24
    eor  r0, r21
    std  Z+24, r0
    ldd  r0, Z+44
    eor  r0, r21
    std  Z+44, r0
    ldd  r0, Z+56
    eor  r0, r21
    std  Z+56, r0
    ldi  r22, 0x02
    ldd  r0, Y+7
    eor  r0, r22
    std  Y+7, r0
    ldd  r0, Z+36
    eor  r0, r22
    std  Z+36, r0
    ldi  r23, 0x04
    ldd  r0, Y+19
    eor  r0, r23
    std  Y+19, r0
    ldd  r0, Y+51
    eor  r0, r23
    std  Y+51, r0
    ldi  r24, 0x06
    ldd  r0, Y+39
    eor  r0, r24
    std  Y+39, r0
    ldi  r25, 0x08
    ldd  r0, Z+7
    eor  r0, r25
    std  Z+7, r0
    ldd  r0, Z+31
    eor  r0, r25
    std  Z+31, r0
    ldi  r26, 0x10
    ldd  r0, Z+11
    eor  r0, r26
    std  Z+11, r0
    ldd  r0, Z+19
    eor  r0, r26
    std  Z+19, r0
    ldd  r0, Z+43
    eor  r0, r26
    std  Z+43, r0
    ldd  r0, Z+51
    eor  r0, r26
    std  Z+51, r0
    ldd  r0, Z+63
    eor  r0, r26
    std  Z+63, r0
    ldi  r27, 0x14
    ldd  r0, Y+43
    eor  r0, r27
    std  Y+43, r0
    ldi  r16, 0x40
    ldd  r0, Z+27
    eor  r0, r16
    std  Z+27, r0
    ldd  r0, Z+35
    eor  r0, r16
    std  Z+35, r0
    ldi  r17, 0x50
    ldd  r0, Z+3
    eor  r0, r17
    std  Z+3, r0
    ldi  r18, 0x64
    ldd  r0, Z+23
    eor  r0, r18
    std  Z+23, r0
    ldi  r19, 0x88
    ldd  r0, Z+55
    eor  r0, r19
    std  Z+55, r0
    ldi  r20, 0x90
    ldd  r0, Z+47
    eor  r0, r20
    std  Z+47, r0
    ldi  r23, 0x9c
    ldd  r0, Z+39
    eor  r0, r23
    std  Z+39, r0
    subi r28, lo8(-128)
    sbci r29, hi8(-128)
    subi r30, lo8(-80)
    sbci r31, hi8(-80)
    ldd  r0, Y+4
    eor  r0, r24
    std  Y+4, r0
    ldd  r0, Y+36
    eor  r0, r25
    std  Y+36, r0
    ldd  r0, Y+3
    eor  r0, r26
    std  Y+3, r0
    ldd  r0, Y+27
    eor  r0, r26
    std  Y+27, r0
    ldd  r0, Y+35
    eor  r0, r26
    std  Y+35, r0
    ldd  r0, Z+55
    eor  r0, r26
    std  Z+55, r0
    ldd  r0, Z+56
    eor  r0, r26
    std  Z+56, r0
    ldd  r0, Y+8
    eor  r0, r27
    std  Y+8, r0
    ldd  r0, Y+56
    eor  r0, r16
    std  Y+56, r0
    ldd  r0, Z+48
    eor  r0, r16
    std  Z+48, r0
    ldd  r0, Y+19
    eor  r0, r17
    std  Y+19, r0
    ldd  r0, Y+43
    eor  r0, r17
    std  Y+43, r0
    ldd  r0, Y+51
    eor  r0, r17
    std  Y+51, r0
    ldd  r0, Y+52
    eor  r0, r18
    std  Y+52, r0
    ldd  r0, Y+15
    eor  r0, r19
    std  Y+15, r0
    ldd  r0, Z+60
    eor  r0, r20
    std  Z+60, r0
    ldd  r0, Z+52
    eor  r0, r23
    std  Z+52, r0
    ldd  r0, Y+0
    eor  r0, r21
    std  Y+0, r0
    ldd  r0, Y+24
    eor  r0, r21
    std  Y+24, r0
    ldd  r0, Y+57
    eor  r0, r21
    std  Y+57, r0
    ldd  r0, Z+61
    eor  r0, r21
    std  Z+61, r0
    ldd  r0, Z+53
    eor  r0, r22
    std  Z+53, r0
    ldi  r16, 0x04
    ldd  r0, Y+16
    eor  r0, r16
    std  Y+16, r0
    ldi  r16, 0x09
    ldd  r0, Y+60
    eor  r0, r16
    std  Y+60, r0
    ldi  r16, 0x11
    ldd  r0, Y+40
    eor  r0, r16
    std  Y+40, r0
    ldd  r0, Y+48
    eor  r0, r16
    std  Y+48, r0
    ldi  r16, 0x19
    ldd  r0, Y+28
    eor  r0, r16
    std  Y+28, r0
    ldi  r16, 0x29
    ldd  r0, Y+20
    eor  r0, r16
    std  Y+20, r0
    ldi  r16, 0x51
    ldd  r0, Y+32
    eor  r0, r16
    std  Y+32, r0
    ldi  r16, 0x68
    ldd  r0, Y+7
    eor  r0, r16
    std  Y+7, r0
    ldi  r16, 0x80
    ldd  r0, Z+63
    eor  r0, r16
    std  Z+63, r0
    ldi  r16, 0xa1
    ldd  r0, Y+44
    eor  r0, r16
    std  Y+44, r0
    ldi  r16, 0xa8
    ldd  r0, Y+31
    eor  r0, r16
    std  Y+31, r0
    ldi  r16, 0xc8
    ldd  r0, Y+23
    eor  r0, r16
    std  Y+23, r0
    ldi  r16, 0xe8
    ldd  r0, Y+39
    eor  r0, r16
    std  Y+39, r0
    ret

.Lpatch5_2:
    ldi  r28, lo8(ducoW + 72)
    ldi  r29, hi8(ducoW + 72)
    ldi  r30, lo8(ducoW + 136)
    ldi  r31, hi8(ducoW + 136)
.Lpatch5_2_body:
    ldi  r16, 0x04
    ldd  r0, Y+7
    eor  r0, r16
    std  Y+7, r0
    ldi  r17, 0x0a
    ldd  r0, Z+48
    eor  r0, r17
    std  Z+48, r0
    ldi  r18, 0x14
    ldd  r0, Y+31
    eor  r0, r18
    std  Y+31, r0
    ldd  r0, Z+60
    eor  r0, r18
    std  Z+60, r0
    ldi  r19, 0x30
    ldd  r0, Y+63
    eor  r0, r19
    std  Y+63, r0
    ldi  r20, 0x40
    ldd  r0, Z+15
    eor  r0, r20
    std  Z+15, r0
    ldi  r21, 0x01
    ldd  r0, Z+12
    eor  r0, r21
    std  Z+12, r0
    ldd  r0, Z+52
    eor  r0, r21
    std  Z+52, r0
    ldi  r22, 0x02
    ldd  r0, Z+24
    eor  r0, r22
    std  Z+24, r0
    ldd  r0, Z+56
    eor  r0, r22
    std  Z+56, r0
    ldi  r23, 0x03
    ldd  r0, Z+44
    eor  r0, r23
    std  Z+44, r0
    ldi  r24, 0x05
    ldd  r0, Z+36
    eor  r0, r24
    std  Z+36, r0
    ldi  r25, 0x08
    ldd  r0, Y+19
    eor  r0, r25
    std  Y+19, r0
    ldd  r0, Y+51
    eor  r0, r25
    std  Y+51, r0
    ldi  r26, 0x0c
    ldd  r0, Y+39
    eor  r0, r26
    std  Y+39, r0
    ldi  r27, 0x10
    ldd  r0, Z+7
    eor  r0, r27
    std  Z+7, r0
    ldd  r0, Z+31
    eor  r0, r27
    std  Z+31, r0
    ldd  r0, Z+55
    eor  r0, r27
    std  Z+55, r0
    ldi  r16, 0x20
    ldd  r0, Z+11
    eor  r0, r16
    std  Z+11, r0
    ldd  r0, Z+19
    eor  r0, r16
    std  Z+19, r0
    ldd  r0, Z+43
    eor  r0, r16
    std  Z+43, r0
    ldd  r0, Z+47
    eor  r0, r16
    std  Z+47, r0
    ldd  r0, Z+51
    eor  r0, r16
    std  Z+51, r0
    ldd  r0, Z+63
    eor  r0, r16
    std  Z+63, r0
    ldi  r17, 0x28
    ldd  r0, Y+43
    eor  r0, r17
    std  Y+43, r0
    ldi  r18, 0x38
    ldd  r0, Z+39
    eor  r0, r18
    std  Z+39, r0
    ldi  r19, 0x50
    ldd  r0, Y+55
    eor  r0, r19
    std  Y+55, r0
    ldi  r20, 0x80
    ldd  r0, Z+27
    eor  r0, r20
    std  Z+27, r0
    ldd  r0, Z+35
    eor  r0, r20
    std  Z+35, r0
    ldi  r26, 0xa0
    ldd  r0, Z+3
    eor  r0, r26
    std  Z+3, r0
    ldi  r25, 0xc8
    ldd  r0, Z+23
    eor  r0, r25
    std  Z+23, r0
    subi r28, lo8(-128)
    sbci r29, hi8(-128)
    subi r30, lo8(-80)
    sbci r31, hi8(-80)
    ldd  r0, Y+15
    eor  r0, r27
    std  Y+15, r0
    ldd  r0, Y+3
    eor  r0, r16
    std  Y+3, r0
    ldd  r0, Y+27
    eor  r0, r16
    std  Y+27, r0
    ldd  r0, Y+35
    eor  r0, r16
    std  Y+35, r0
    ldd  r0, Z+55
    eor  r0, r16
    std  Z+55, r0
    ldd  r0, Z+56
    eor  r0, r16
    std  Z+56, r0
    ldd  r0, Y+8
    eor  r0, r17
    std  Y+8, r0
    ldd  r0, Z+52
    eor  r0, r18
    std  Z+52, r0
    ldd  r0, Y+31
    eor  r0, r19
    std  Y+31, r0
    ldd  r0, Y+56
    eor  r0, r20
    std  Y+56, r0
    ldd  r0, Z+48
    eor  r0, r20
    std  Z+48, r0
    ldd  r0, Y+19
    eor  r0, r26
    std  Y+19, r0
    ldd  r0, Y+43
    eor  r0, r26
    std  Y+43, r0
    ldd  r0, Y+51
    eor  r0, r26
    std  Y+51, r0
    ldd  r0, Y+52
    eor  r0, r25
    std  Y+52, r0
    ldd  r0, Y+12
    eor  r0, r21
    std  Y+12, r0
    ldd  r0, Y+45
    eor  r0, r21
    std  Y+45, r0
    ldd  r0, Y+0
    eor  r0, r22
    std  Y+0, r0
    ldd  r0, Y+24
    eor  r0, r22
    std  Y+24, r0
    ldd  r0, Y+57
    eor  r0, r22
    std  Y+57, r0
    ldd  r0, Z+61
    eor  r0, r23
    std  Z+61, r0
    ldd  r0, Z+53
    eor  r0, r24
    std  Z+53, r0
    ldi  r16, 0x08
    ldd  r0, Y+16
    eor  r0, r16
    std  Y+16, r0
    ldi  r16, 0x0c
    ldd  r0, Y+4
    eor  r0, r16
    std  Y+4, r0
    ldi  r16, 0x11
    ldd  r0, Y+36
    eor  r0, r16
    std  Y+36, r0
    ldi  r16, 0x12
    ldd  r0, Y+60
    eor  r0, r16
    std  Y+60, r0
    ldi  r16, 0x21
    ldd  r0, Z+60
    eor  r0, r16
    std  Z+60, r0
    ldi  r16, 0x22
    ldd  r0, Y+40
    eor  r0, r16
    std  Y+40, r0
    ldd  r0, Y+48
    eor  r0, r16
    std  Y+48, r0
    ldi  r16, 0x33
    ldd  r0, Y+28
    eor  r0, r16
    std  Y+28, r0
    ldi  r16, 0x42
    ldd  r0, Y+44
    eor  r0, r16
    std  Y+44, r0
    ldi  r16, 0x53
    ldd  r0, Y+20
    eor  r0, r16
    std  Y+20, r0
    ldi  r16, 0x90
    ldd  r0, Y+23
    eor  r0, r16
    std  Y+23, r0
    ldi  r16, 0xa2
    ldd  r0, Y+32
    eor  r0, r16
    std  Y+32, r0
    ldi  r16, 0xd0
    ldd  r0, Y+7
    eor  r0, r16
    std  Y+7, r0
    ldd  r0, Y+39
    eor  r0, r16
    std  Y+39, r0
    ret

.Lpatch5_4:
    ldi  r28, lo8(ducoW + 72)
    ldi  r29, hi8(ducoW + 72)
    ldi  r30, lo8(ducoW + 136)
    ldi  r31, hi8(ducoW + 136)
.Lpatch5_4_body:
    ldi  r16, 0x08
    ldd  r0, Y+7
    eor  r0, r16
    std  Y+7, r0
    ldi  r17, 0x10
    ldd  r0, Y+19
    eor  r0, r17
    std  Y+19, r0
    ldd  r0, Y+51
    eor  r0, r17
    std  Y+51, r0
    ldi  r18, 0x14
    ldd  r0, Z+48
    eor  r0, r18
    std  Z+48, r0
    ldi  r19, 0x18
    ldd  r0, Y+39
    eor  r0, r19
    std  Y+39, r0
    ldi  r20, 0x28
    ldd  r0, Y+31
    eor  r0, r20
    std  Y+31, r0
    ldd  r0, Z+60
    eor  r0, r20
    std  Z+60, r0
    ldi  r21, 0x60
    ldd  r0, Y+63
    eor  r0, r21
    std  Y+63, r0
    ldi  r22, 0x80
    ldd  r0, Z+15
    eor  r0, r22
    std  Z+15, r0
    ldi  r23, 0x01
    ldd  r0, Z+0
    eor  r0, r23
    std  Z+0, r0
    ldd  r0, Z+20
    eor  r0, r23
    std  Z+20, r0
    ldd  r0, Z+32
    eor  r0, r23
    std  Z+32, r0
    ldi  r24, 0x02
    ldd  r0, Z+12
    eor  r0, r24
    std  Z+12, r0
    ldd  r0, Z+52
    eor  r0, r24
    std  Z+52, r0
    ldi  r25, 0x04
    ldd  r0, Z+56
    eor  r0, r25
    std  Z+56, r0
    ldi  r26, 0x05
    ldd  r0, Z+24
    eor  r0, r26
    std  Z+24, r0
    ldi  r27, 0x06
    ldd  r0, Z+44
    eor  r0, r27
    std  Z+44, r0
    ldi  r16, 0x0a
    ldd  r0, Z+36
    eor  r0, r16
    std  Z+36, r0
    ldi  r17, 0x20
    ldd  r0, Z+7
    eor  r0, r17
    std  Z+7, r0
    ldd  r0, Z+31
    eor  r0, r17
    std  Z+31, r0
    ldd  r0, Z+55
    eor  r0, r17
    std  Z+55, r0
    ldi  r18, 0x40
    ldd  r0, Z+3
    eor  r0, r18
    std  Z+3, r0
    ldd  r0, Z+11
    eor  r0, r18
    std  Z+11, r0
    ldd  r0, Z+19
    eor  r0, r18
    std  Z+19, r0
    ldd  r0, Z+43
    eor  r0, r18
    std  Z+43, r0
    ldd  r0, Z+47
    eor  r0, r18
    std  Z+47, r0
    ldd  r0, Z+51
    eor  r0, r18
    std  Z+51, r0
    ldd  r0, Z+63
    eor  r0, r18
    std  Z+63, r0
    ldi  r19, 0x50
    ldd  r0, Y+43
    eor  r0, r19
    std  Y+43, r0
    ldi  r20, 0x70
    ldd  r0, Z+39
    eor  r0, r20
    std  Z+39, r0
    ldi  r21, 0x90
    ldd  r0, Z+23
    eor  r0, r21
    std  Z+23, r0
    ldi  r22, 0xa0
    ldd  r0, Y+55
    eor  r0, r22
    std  Y+55, r0
    subi r28, lo8(-128)
    sbci r29, hi8(-128)
    subi r30, lo8(-80)
    sbci r31, hi8(-80)
    ldd  r0, Z+61
    eor  r0, r27
    std  Z+61, r0
    ldd  r0, Z+53
    eor  r0, r16
    std  Z+53, r0
    ldd  r0, Y+15
    eor  r0, r17
    std  Y+15, r0
    ldd  r0, Y+23
    eor  r0, r17
    std  Y+23, r0
    ldd  r0, Y+3
    eor  r0, r18
    std  Y+3, r0
    ldd  r0, Y+19
    eor  r0, r18
    std  Y+19, r0
    ldd  r0, Y+27
    eor  r0, r18
    std  Y+27, r0
    ldd  r0, Y+35
    eor  r0, r18
    std  Y+35, r0
    ldd  r0, Y+43
    eor  r0, r18
    std  Y+43, r0
    ldd  r0, Y+51
    eor  r0, r18
    std  Y+51, r0
    ldd  r0, Z+55
    eor  r0, r18
    std  Z+55, r0
    ldd  r0, Z+56
    eor  r0, r18
    std  Z+56, r0
    ldd  r0, Y+8
    eor  r0, r19
    std  Y+8, r0
    ldd  r0, Z+52
    eor  r0, r20
    std  Z+52, r0
    ldd  r0, Y+52
    eor  r0, r21
    std  Y+52, r0
    ldd  r0, Y+7
    eor  r0, r22
    std  Y+7, r0
    ldd  r0, Y+31
    eor  r0, r22
    std  Y+31, r0
    ldd  r0, Y+39
    eor  r0, r22
    std  Y+39, r0
    ldd  r0, Y+33
    eor  r0, r23
    std  Y+33, r0
    ldd  r0, Y+53
    eor  r0, r23
    std  Y+53, r0
    ldd  r0, Z+49
    eor  r0, r23
    std  Z+49, r0
    ldd  r0, Y+12
    eor  r0, r24
    std  Y+12, r0
    ldd  r0, Y+45
    eor  r0, r24
    std  Y+45, r0
    ldd  r0, Y+0
    eor  r0, r25
    std  Y+0, r0
    ldd  r0, Y+24
    eor  r0, r25
    std  Y+24, r0
    ldd  r0, Y+57
    eor  r0, r26
    std  Y+57, r0
    ldi  r16, 0x11
    ldd  r0, Y+16
    eor  r0, r16
    std  Y+16, r0
    ldi  r16, 0x19
    ldd  r0, Y+4
    eor  r0, r16
    std  Y+4, r0
    ldi  r16, 0x23
    ldd  r0, Y+36
    eor  r0, r16
    std  Y+36, r0
    ldi  r16, 0x24
    ldd  r0, Y+60
    eor  r0, r16
    std  Y+60, r0
    ldi  r16, 0x42
    ldd  r0, Z+60
    eor  r0, r16
    std  Z+60, r0
    ldi  r16, 0x44
    ldd  r0, Y+32
    eor  r0, r16
    std  Y+32, r0
    ldi  r16, 0x45
    ldd  r0, Y+40
    eor  r0, r16
    std  Y+40, r0
    ldd  r0, Y+48
    eor  r0, r16
    std  Y+48, r0
    ldi  r16, 0x66
    ldd  r0, Y+28
    eor  r0, r16
    std  Y+28, r0
    ldi  r16, 0x84
    ldd  r0, Y+44
    eor  r0, r16
    std  Y+44, r0
    ldi  r16, 0xa7
    ldd  r0, Y+20
    eor  r0, r16
    std  Y+20, r0
    ret

.Lpatch5_8:
    ldi  r28, lo8(ducoW + 72)
    ldi  r29, hi8(ducoW + 72)
    ldi  r30, lo8(ducoW + 136)
    ldi  r31, hi8(ducoW + 136)
.Lpatch5_8_body:
    ldi  r16, 0x10
    ldd  r0, Y+7
    eor  r0, r16
    std  Y+7, r0
    ldi  r17, 0x28
    ldd  r0, Z+48
    eor  r0, r17
    std  Z+48, r0
    ldi  r18, 0x30
    ldd  r0, Y+39
    eor  r0, r18
    std  Y+39, r0
    ldi  r19, 0x50
    ldd  r0, Y+31
    eor  r0, r19
    std  Y+31, r0
    ldd  r0, Z+60
    eor  r0, r19
    std  Z+60, r0
    ldi  r20, 0xc0
    ldd  r0, Y+63
    eor  r0, r20
    std  Y+63, r0
    ldi  r21, 0x01
    ldd  r0, Y+52
    eor  r0, r21
    std  Y+52, r0
    ldi  r22, 0x02
    ldd  r0, Z+0
    eor  r0, r22
    std  Z+0, r0
    ldd  r0, Z+32
    eor  r0, r22
    std  Z+32, r0
    ldi  r23, 0x03
    ldd  r0, Z+20
    eor  r0, r23
    std  Z+20, r0
    ldi  r24, 0x04
    ldd  r0, Z+52
    eor  r0, r24
    std  Z+52, r0
    ldi  r25, 0x05
    ldd  r0, Z+12
    eor  r0, r25
    std  Z+12, r0
    ldi  r26, 0x08
    ldd  r0, Z+56
    eor  r0, r26
    std  Z+56, r0
    ldi  r27, 0x0a
    ldd  r0, Z+24
    eor  r0, r27
    std  Z+24, r0
    ldi  r16, 0x0c
    ldd  r0, Z+44
    eor  r0, r16
    std  Z+44, r0
    ldi  r17, 0x14
    ldd  r0, Z+36
    eor  r0, r17
    std  Z+36, r0
    ldi  r18, 0x20
    ldd  r0, Y+19
    eor  r0, r18
    std  Y+19, r0
    ldd  r0, Y+51
    eor  r0, r18
    std  Y+51, r0
    ldd  r0, Z+23
    eor  r0, r18
    std  Z+23, r0
    ldi  r19, 0x40
    ldd  r0, Y+55
    eor  r0, r19
    std  Y+55, r0
    ldd  r0, Z+7
    eor  r0, r19
    std  Z+7, r0
    ldd  r0, Z+31
    eor  r0, r19
    std  Z+31, r0
    ldd  r0, Z+55
    eor  r0, r19
    std  Z+55, r0
    ldi  r20, 0x80
    ldd  r0, Z+3
    eor  r0, r20
    std  Z+3, r0
    ldd  r0, Z+11
    eor  r0, r20
    std  Z+11, r0
    ldd  r0, Z+19
    eor  r0, r20
    std  Z+19, r0
    ldd  r0, Z+43
    eor  r0, r20
    std  Z+43, r0
    ldd  r0, Z+47
    eor  r0, r20
    std  Z+47, r0
    ldd  r0, Z+51
    eor  r0, r20
    std  Z+51, r0
    ldd  r0, Z+63
    eor  r0, r20
    std  Z+63, r0
    ldi  r17, 0xa0
    ldd  r0, Y+43
    eor  r0, r17
    std  Y+43, r0
    ldi  r16, 0xe0
    ldd  r0, Z+39
    eor  r0, r16
    std  Z+39, r0
    subi r28, lo8(-128)
    sbci r29, hi8(-128)
    subi r30, lo8(-80)
    sbci r31, hi8(-80)
    ldd  r0, Y+52
    eor  r0, r18
    std  Y+52, r0
    ldd  r0, Y+7
    eor  r0, r19
    std  Y+7, r0
    ldd  r0, Y+15
    eor  r0, r19
    std  Y+15, r0
    ldd  r0, Y+23
    eor  r0, r19
    std  Y+23, r0
    ldd  r0, Y+31
    eor  r0, r19
    std  Y+31, r0
    ldd  r0, Y+39
    eor  r0, r19
    std  Y+39, r0
    ldd  r0, Y+3
    eor  r0, r20
    std  Y+3, r0
    ldd  r0, Y+19
    eor  r0, r20
    std  Y+19, r0
    ldd  r0, Y+27
    eor  r0, r20
    std  Y+27, r0
    ldd  r0, Y+35
    eor  r0, r20
    std  Y+35, r0
    ldd  r0, Y+43
    eor  r0, r20
    std  Y+43, r0
    ldd  r0, Y+51
    eor  r0, r20
    std  Y+51, r0
    ldd  r0, Z+55
    eor  r0, r20
    std  Z+55, r0
    ldd  r0, Z+56
    eor  r0, r20
    std  Z+56, r0
    ldd  r0, Y+8
    eor  r0, r17
    std  Y+8, r0
    ldd  r0, Z+52
    eor  r0, r16
    std  Z+52, r0
    ldd  r0, Y+21
    eor  r0, r21
    std  Y+21, r0
    ldd  r0, Y+33
    eor  r0, r22
    std  Y+33, r0
    ldd  r0, Z+49
    eor  r0, r22
    std  Z+49, r0
    ldd  r0, Y+53
    eor  r0, r23
    std  Y+53, r0
    ldd  r0, Y+12
    eor  r0, r24
    std  Y+12, r0
    ldd  r0, Y+45
    eor  r0, r25
    std  Y+45, r0
    ldd  r0, Y+0
    eor  r0, r26
    std  Y+0, r0
    ldd  r0, Y+24
    eor  r0, r26
    std  Y+24, r0
    ldd  r0, Y+44
    eor  r0, r26
    std  Y+44, r0
    ldd  r0, Y+57
    eor  r0, r27
    std  Y+57, r0
    ldi  r16, 0x0c
    ldd  r0, Z+61
    eor  r0, r16
    std  Z+61, r0
    ldi  r16, 0x14
    ldd  r0, Z+53
    eor  r0, r16
    std  Z+53, r0
    ldi  r16, 0x22
    ldd  r0, Y+16
    eor  r0, r16
    std  Y+16, r0
    ldi  r16, 0x33
    ldd  r0, Y+4
    eor  r0, r16
    std  Y+4, r0
    ldi  r16, 0x47
    ldd  r0, Y+36
    eor  r0, r16
    std  Y+36, r0
    ldi  r16, 0x48
    ldd  r0, Y+60
    eor  r0, r16
    std  Y+60, r0
    ldi  r16, 0x4e
    ldd  r0, Y+20
    eor  r0, r16
    std  Y+20, r0
    ldi  r16, 0x84
    ldd  r0, Z+60
    eor  r0, r16
    std  Z+60, r0
    ldi  r16, 0x88
    ldd  r0, Y+32
    eor  r0, r16
    std  Y+32, r0
    ldi  r16, 0x8a
    ldd  r0, Y+40
    eor  r0, r16
    std  Y+40, r0
    ldd  r0, Y+48
    eor  r0, r16
    std  Y+48, r0
    ldi  r16, 0xcd
    ldd  r0, Y+28
    eor  r0, r16
    std  Y+28, r0
    ret


/* --------------------------------------------------------------------------
 * uint8_t hydraMineBatch(uint16_t jobLimit)  [AVR-GCC C/C++ ABI]
 * Input : r25:r24 = 16-bit inclusive jobLimit (0..65500), GPIOR0 = ST_MINING (3).
 * Output: r24 = 0 (slice done or preempted), 1 (found, nonce in ducoCurCand),
 *               2 (exhausted, jobLimit in ducoCurCand).
 * Clobbers: r0, r18..r27, r30:r31, SREG, GPIOR1, GPIOR2.
 * Preserves: r1 (= 0), r2..r17, r28:r29.
 * -------------------------------------------------------------------------- */
.global hydraMineBatch
.type hydraMineBatch,@function
hydraMineBatch:
    push r28
    push r29
    .irp reg,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17
        push r\reg
    .endr
    lds  r18, ducoRegU
    out  _SFR_IO_ADDR(GPIOR1), r18
    lds  r18, ducoRegLen
    out  _SFR_IO_ADDR(GPIOR2), r18

    sts  ducoJobLim + 0, r24
    sts  ducoJobLim + 1, r25
    ldi  r18, 16
    sts  ducoDecLeft, r18

.Lbatch_decade_loop:
    /* Service an enabled or WDTON fuse-forced watchdog each decade; WDR alone does not enable it. */
    wdr
    lds  r24, ducoJobLim + 0
    lds  r25, ducoJobLim + 1
    lds  r18, ducoCurCand + 0
    lds  r19, ducoCurCand + 1
    sub  r24, r18
    sbc  r25, r19
    cpi  r24, 9
    cpc  r25, r1
    brsh .Lrun_full_decade
    rjmp .Ltail_lt9_entry

.Lrun_full_decade:
    in   r20, _SFR_IO_ADDR(GPIOR2)
    andi r20, 7
    in   r21, _SFR_IO_ADDR(GPIOR1)
    cpi  r20, 5
    breq .Ldec_len5
    cpi  r20, 4
    brne 1f
    rjmp .Ldec_len4
1:  cpi  r20, 3
    brne 2f
    rjmp .Ldec_len3
2:  rjmp .Ldec_len12

/* ---- 5-digit decade sequencer (10000..65500) ---- */
.Ldec_len5:
    tst  r21
    breq .Ldec_len5_fwd
    rjmp .Ldec_len5_rev
.Ldec_len5_fwd:
    dec5_step 0, .Lpatch5_8
    dec5_step 8, .Lpatch5_1
    dec5_step 9, .Lpatch5_8
    dec5_step 1, .Lpatch5_2
    dec5_step 3, .Lpatch5_1
    dec5_step 2, .Lpatch5_4
    dec5_step 6, .Lpatch5_1
    dec5_step 7, .Lpatch5_2
    dec5_step 5, .Lpatch5_1
    dec5_step 4, 0, 1
    rjmp .Ldecade_all_missed

.Ldec_len5_rev:
    dec5_step 4, .Lpatch5_1
    dec5_step 5, .Lpatch5_2
    dec5_step 7, .Lpatch5_1
    dec5_step 6, .Lpatch5_4
    dec5_step 2, .Lpatch5_1
    dec5_step 3, .Lpatch5_2
    dec5_step 1, .Lpatch5_8
    dec5_step 9, .Lpatch5_1
    dec5_step 8, .Lpatch5_8
    dec5_step 0, 0, 1
    rjmp .Ldecade_all_missed

/* ---- 4-digit decade sequencer (1000..9999) ---- */
.Ldec_len4:
    tst  r21
    breq .Ldec_len4_fwd
    rjmp .Ldec_len4_rev
.Ldec_len4_fwd:
    dec4_step 0, .Lpatch4_8
    dec4_step 8, .Lstep4_1
    dec4_step 9, .Lpatch4_8
    dec4_step 1, .Lstep4_2
    dec4_step 3, .Lstep4_1
    dec4_step 2, .Lpatch4_4
    dec4_step 6, .Lstep4_1
    dec4_step 7, .Lstep4_2
    dec4_step 5, .Lstep4_1
    dec4_step 4, 0, 1
    rjmp .Ldecade_all_missed

.Ldec_len4_rev:
    dec4_step 4, .Lstep4_1
    dec4_step 5, .Lstep4_2
    dec4_step 7, .Lstep4_1
    dec4_step 6, .Lpatch4_4
    dec4_step 2, .Lstep4_1
    dec4_step 3, .Lstep4_2
    dec4_step 1, .Lpatch4_8
    dec4_step 9, .Lstep4_1
    dec4_step 8, .Lpatch4_8
    dec4_step 0, 0, 1
    rjmp .Ldecade_all_missed

/* ---- 3-digit decade sequencer (100..999) ---- */
.Ldec_len3:
    tst  r21
    breq .Ldec_len3_fwd
    rjmp .Ldec_len3_rev
.Ldec_len3_fwd:
    dec3_step 0, .Lpatch3_8
    dec3_step 8, .Lpatch3_1
    dec3_step 9, .Lpatch3_8
    dec3_step 1, .Lpatch3_2
    dec3_step 3, .Lpatch3_1
    dec3_step 2, .Lpatch3_4
    dec3_step 6, .Lpatch3_1
    dec3_step 7, .Lpatch3_2
    dec3_step 5, .Lpatch3_1
    dec3_step 4, 0, 1
    rjmp .Ldecade_all_missed

.Ldec_len3_rev:
    dec3_step 4, .Lpatch3_1
    dec3_step 5, .Lpatch3_2
    dec3_step 7, .Lpatch3_1
    dec3_step 6, .Lpatch3_4
    dec3_step 2, .Lpatch3_1
    dec3_step 3, .Lpatch3_2
    dec3_step 1, .Lpatch3_8
    dec3_step 9, .Lpatch3_1
    dec3_step 8, .Lpatch3_8
    dec3_step 0, 0, 1
    rjmp .Ldecade_all_missed

/* ---- 1..2-digit decade sequencer (0..99) ---- */
.Ldec_len12:
    tst  r21
    breq .Ldec_len12_fwd
    rjmp .Ldec_len12_rev
.Ldec_len12_fwd:
    dec12_step 0, 8
    dec12_step 8, 1
    dec12_step 9, 8
    dec12_step 1, 2
    dec12_step 3, 1
    dec12_step 2, 4
    dec12_step 6, 1
    dec12_step 7, 2
    dec12_step 5, 1
    dec12_step 4, 0, 1
    rjmp .Ldecade_all_missed

.Ldec_len12_rev:
    dec12_step 4, 1
    dec12_step 5, 2
    dec12_step 7, 1
    dec12_step 6, 4
    dec12_step 2, 1
    dec12_step 3, 2
    dec12_step 1, 8
    dec12_step 9, 1
    dec12_step 8, 8
    dec12_step 0, 0, 1
    rjmp .Ldecade_all_missed

.Ldec_stopped:
    cpi  r22, HIT_MARKER
    breq 1f
    rjmp .Lmine_ret_0
1:  in   r18, _SFR_IO_ADDR(GPIOR1)
    lds  r24, ducoCurCand + 0
    lds  r25, ducoCurCand + 1
    add  r24, r18
    adc  r25, r1
    sts  ducoCurCand + 0, r24
    sts  ducoCurCand + 1, r25
    rjmp .Lmine_ret_1

.Ldecade_all_missed:
    lds  r24, ducoCurCand + 0
    lds  r25, ducoCurCand + 1
    adiw r24, 9
    lds  r18, ducoJobLim + 0
    lds  r19, ducoJobLim + 1
    cp   r24, r18
    cpc  r25, r19
    brne .Ladvance_next_decade
    sts  ducoCurCand + 0, r24
    sts  ducoCurCand + 1, r25
    rjmp .Lmine_ret_2

.Ladvance_next_decade:
    adiw r24, 1
    sts  ducoCurCand + 0, r24
    sts  ducoCurCand + 1, r25

    /* Fast inline delta=4 tail sync for L==5 (6 bytes) and L==3 (1 byte) */
    in   r21, _SFR_IO_ADDR(GPIOR2)
    andi r21, 7
    cpi  r21, 5
    brne 7f
    ldi  r30, lo8(ducoTailBlk + 8)
    ldi  r31, hi8(ducoTailBlk + 8)
    ldd  r0, Z+0
    ldi  r18, 0x40
    eor  r0, r18
    std  Z+0, r0
    ldd  r0, Z+1
    ldi  r18, 0xa7
    eor  r0, r18
    std  Z+1, r0
    ldd  r0, Z+2
    ldi  r18, 0x04
    eor  r0, r18
    std  Z+2, r0
    ldd  r0, Z+3
    ldi  r18, 0x24
    eor  r0, r18
    std  Z+3, r0
    ldd  r0, Z+4
    ldi  r18, 0x45
    eor  r0, r18
    std  Z+4, r0
    ldd  r0, Z+5
    ldi  r18, 0x26
    eor  r0, r18
    std  Z+5, r0
    rjmp 9f
7:  cpi  r21, 3
    brne 9f
    lds  r0, ducoTailBlk + 14
    ldi  r18, 0x04
    eor  r0, r18
    sts  ducoTailBlk + 14, r0
9:
    cpi  r21, 1
    breq .Ldo_grow_len
    clr  r20
.Lchk_all_nines:
    call .Lptr_suf_lane
    ld   r18, X
    cpi  r18, '9'
    breq 0f
    rjmp .Linc_higher_digits
0:  inc  r20
    mov  r19, r21
    dec  r19
    cp   r20, r19
    brlo .Lchk_all_nines

.Ldo_grow_len:
    out  _SFR_IO_ADDR(GPIOR1), r1
    ldi  r26, lo8(ducoW + 40)
    ldi  r27, hi8(ducoW + 40)
    ldi  r18, 8
1:  st   X+, r1
    dec  r18
    brne 1b

    inc  r21
    out  _SFR_IO_ADDR(GPIOR2), r21
    ldi  r18, '1'
    sts  ducoW + 43, r18
    ldi  r20, 1
.Lgrow_zero_fill:
    call .Lptr_suf_lane
    ldi  r18, '0'
    st   X, r18
    inc  r20
    cp   r20, r21
    brlo .Lgrow_zero_fill

    call .Lptr_suf_lane
    ldi  r18, 0x80
    st   X, r18

    lds  r18, ducoW + 60
    subi r18, lo8(-8)
    sts  ducoW + 60, r18

    lds  r18, ducoNegKW15Lo
    subi r18, 8
    sts  ducoNegKW15Lo, r18

    cpi  r21, 4
    brne 2f
    lds  r19, ducoActiveBase + 15
    subi r19, 0x80
    sts  ducoActiveBase + 15, r19
2:  call .Lexpand64_and_fold
    call .Lrefresh_decade_base
    rjmp .Lcheck_batch_next_dec

.Linc_higher_digits:
    mov  r20, r21
    subi r20, 2
.Linc_hi_loop:
    call .Lptr_suf_lane
    ld   r18, X
    cpi  r18, '9'
    brne .Linc_hi_no_wrap
    ldi  r19, '0'
    st   X, r19
    push r20
    ldi  r22, 9
    call .Lapply_pos_diff_fast
    pop  r20
    dec  r20
    rjmp .Linc_hi_loop

.Linc_hi_no_wrap:
    mov  r22, r18
    inc  r18
    st   X, r18
    eor  r22, r18
    call .Lapply_pos_diff_fast
    call .Lrefresh_decade_base

.Lcheck_batch_next_dec:
    lds  r18, ducoDecLeft
    dec  r18
    sts  ducoDecLeft, r18
    breq 1f
    rjmp .Lbatch_decade_loop
1:  rjmp .Lmine_ret_0

/* Exact canonical tail (< 9 remaining nonces at the end of a job). */
.Ltail_lt9_entry:
    in   r18, _SFR_IO_ADDR(GPIOR1)
    tst  r18
    breq .Ltail_sync_u0
    out  _SFR_IO_ADDR(GPIOR1), r1
    in   r20, _SFR_IO_ADDR(GPIOR2)
    andi r20, 7
    dec  r20
    mov  r22, r18
    call .Lapply_pos_diff_fast
.Ltail_sync_u0:
    call .Lrecompute_single_u_tail

.Ltail_cand_loop:
    in   r25, _SFR_IO_ADDR(GPIOR1)
    in   r20, _SFR_IO_ADDR(GPIOR2)
    andi r20, 7
    cpi  r20, 5
    brne 1f
    rcall .Leval_d5_cand
    rjmp 2f
1:  rcall .Leval_le4_cand
2:  breq .Ltail_cand_missed
    cpi  r22, HIT_MARKER
    breq .Lmine_ret_1
    rjmp .Lmine_ret_0

.Ltail_cand_missed:
    lds  r24, ducoCurCand + 0
    lds  r25, ducoCurCand + 1
    lds  r18, ducoJobLim + 0
    lds  r19, ducoJobLim + 1
    cp   r24, r18
    cpc  r25, r19
    brne .Ltail_step_plus1
    rjmp .Lmine_ret_2

.Ltail_step_plus1:
    adiw r24, 1
    sts  ducoCurCand + 0, r24
    sts  ducoCurCand + 1, r25
    in   r18, _SFR_IO_ADDR(GPIOR1)
    mov  r22, r18
    inc  r18
    out  _SFR_IO_ADDR(GPIOR1), r18
    eor  r22, r18
    in   r20, _SFR_IO_ADDR(GPIOR2)
    andi r20, 7
    dec  r20
    call .Lapply_pos_diff_fast
    call .Lrecompute_single_u_tail
    rjmp .Ltail_cand_loop

.Lmine_ret_0:
    clr  r24
    rjmp .Lmine_batch_ret
.Lmine_ret_1:
    ldi  r24, 1
    rjmp .Lmine_batch_ret
.Lmine_ret_2:
    ldi  r24, 2
.Lmine_batch_ret:
    in   r18, _SFR_IO_ADDR(GPIOR1)
    sts  ducoRegU, r18
    in   r18, _SFR_IO_ADDR(GPIOR2)
    sts  ducoRegLen, r18
    .irp reg,17,16,15,14,13,12,11,10,9,8,7,6,5,4,3,2
        pop r\reg
    .endr
    pop  r29
    pop  r28
    ret
.size hydraMineBatch, .-hydraMineBatch

/* --------------------------------------------------------------------------
 * Safe-Decade R11..13 Collapsed L == 5 Evaluator (10000..65500)
 * -------------------------------------------------------------------------- */
.Leval_d5_cand:
    out  _SFR_IO_ADDR(GPIOR1), r25
    in   r24, _SFR_IO_ADDR(GPIOR2)
    sbrs r24, 7
    rjmp .Leval_d5_slow

    ldi  r26, lo8(ducoDec5Fast)
    ldi  r27, hi8(ducoDec5Fast)
    .irp reg,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21
        ld r\reg, X+
    .endr

    ld   r23, X+
    add  r25, r23
    ld   r22, X+
    and  r22, r25
    ld   r0,  X+
    eor  r22, r0
    add  r9,  r22

    ldi  r24, 64
    mul  r25, r24
    or   r16, r0
    or   r17, r1
    and  r0,  r12
    mov  r23, r0

    ldi  r24, 32
    mul  r25, r24
    add  r10, r1
    add  r13, r0
    clr  r1

    ld   r22, X+
    and  r22, r10
    ld   r0,  X+
    eor  r22, r0
    ld   r0,  X+
    mov  r24, r17
    eor  r24, r0
    and  r24, r13
    eor  r24, r0
    add  r2,  r22
    adc  r3,  r1
    adc  r4,  r23
    adc  r5,  r24

    rot_a_add_e328 10, 6
    rjmp .Ld5_r14_common

.Leval_d5_slow:
    ldi  r26, lo8(ducoDec5Base)
    ldi  r27, hi8(ducoDec5Base)
    .irp reg,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21
        ld r\reg, X+
    .endr
    ld   r23, X+
    add  r25, r23
    ld   r22, X+
    and  r22, r25
    ld   r0,  X+
    eor  r22, r0
    add  r9,  r22
    ldi  r24, 64
    mul  r25, r24
    or   r16, r0
    or   r17, r1
    ldi  r24, 32
    mul  r25, r24
    mov  r24, r0
    add  r10, r1
    clr  r1
    adc  r11, r1
    adc  r12, r1
    adc  r13, r24
    ch_add328 10, 14, 18, 2, 0
    rot_a_add_e328 10, 6
    .irp reg,18,19,20,21
        ld r\reg, X+
    .endr

.Ld5_r14_common:
    ch_add328 6, 10, 14, 18, 0
    rot_a_add_e328 6, 2

    ch_add328 2, 6, 10, 14, 0
    rot_a_add_e328 2, 18

    ldi  r30, lo8(ducoW + 64)
    ldi  r31, hi8(ducoW + 64)
    ldi  r28, lo8(ducoDecadeWK)
    ldi  r29, hi8(ducoDecadeWK)

    load_w_add328 14
    ch_add328 18, 2, 6, 10, 0
    rot_a_add_e328 18, 14

    load_wz_disp_add328 10, 0
    ch_add328 14, 18, 2, 6, 0
    rot_a_add_e328 14, 10

    load_wy_add328 6
    ch_add328 10, 14, 18, 2, 1
    rot_a_add_e328 10, 6

    load_wz_disp_add328 2, 8
    par_nok_add328 6, 10, 14, 18
    rot_a_add_e328 6, 2

    load_wz_disp_add328 18, 12
    par_nok_add328 2, 6, 10, 14
    rot_a_add_e328 2, 18

    load_wy_add328 14
    par_k_add328 18, 2, 6, 10, 0x6ed9eba1
    rot_a_add_e328 18, 14

    load_wz_disp_add328 10, 20
    par_nok_add328 14, 18, 2, 6
    rot_a_add_e328 14, 10

    load_wz_disp_add328 6, 24
    par_nok_add328 10, 14, 18, 2
    rot_a_add_e328 10, 6

    load_wy_add328 2
    par_k_add328 6, 10, 14, 18, 0x6ed9eba1
    rot_a_add_e328 6, 2

    load_wz_disp_add328 18, 32
    par_nok_add328 2, 6, 10, 14
    rot_a_add_e328 2, 18

    load_wy_add328 14
    par_k_add328 18, 2, 6, 10, 0x6ed9eba1
    rot_a_add_e328 18, 14

    load_wz_disp_add328 10, 40
    par_k_add328 14, 18, 2, 6, 0x6ed9eba1
    rot_a_add_e328 14, 10

    load_wz_disp_add328 6, 44
    par_nok_add328 10, 14, 18, 2
    rot_a_add_e328 10, 6

    load_wy_add328 2
    par_k_add328 6, 10, 14, 18, 0x6ed9eba1
    rot_a_add_e328 6, 2

    load_wz_disp_add328 18, 52
    par_k_add328 2, 6, 10, 14, 0x6ed9eba1
    rot_a_add_e328 2, 18

    load_wz_disp_add328 14, 56
    par_nok_add328 18, 2, 6, 10
    rot_a_add_e328 18, 14

    load_wy_add328 10
    par_k_add328 14, 18, 2, 6, 0x6ed9eba1
    rot_a_add_e328 14, 10

    ldi  r30, lo8(ducoW + 132)
    ldi  r31, hi8(ducoW + 132)
    rjmp .Lrounds_33_69

/* --------------------------------------------------------------------------
 * R11+R12 Collapsed L <= 4 Evaluator (0..9999) + Boundary Fallback
 * -------------------------------------------------------------------------- */
.Leval_le4_cand:
    out  _SFR_IO_ADDR(GPIOR1), r25
    in   r24, _SFR_IO_ADDR(GPIOR2)
    sbrc r24, 7
    rjmp .Leval_le4_fast
    rjmp .Leval_le4_slow

.Leval_le4_fast:
    ldi  r26, lo8(ducoDecLe4Fast)
    ldi  r27, hi8(ducoDecLe4Fast)
    .irp reg,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21
        ld r\reg, X+
    .endr
    ld   r23, X+                /* a11ByteK (+20) */
    add  r25, r23               /* h = a11ByteK + u */
    ld   r22, X+                /* c12XorD12K (+21) */
    and  r22, r25
    ld   r0,  X+                /* d12K (+22) */
    eor  r22, r0                /* Ch11_byte_k */

    lds  r24, ducoLe4Mode
    cpi  r24, 4
    brne 1f
    rjmp .Lle4_fast_l4
1:  cpi  r24, 3
    brne 2f
    rjmp .Lle4_fast_l3
2:
    cpi  r24, 2
    breq .Lle4_fast_l2

    /* L == 1 (k = 3: R11 collapsed) */
    add  r13, r22
    ldi  r24, 64
    mul  r25, r24
    or   r20, r0
    or   r21, r1
    ldi  r24, 32
    mul  r25, r24
    mov  r24, r0
    add  r14, r1
    clr  r1
    adc  r15, r1
    adc  r16, r1
    adc  r17, r24
    rjmp .Lle4_r12_full

.Lle4_fast_l2:                  /* L == 2 (k = 2: R11 collapsed) */
    add  r12, r22
    adc  r13, r1
    ldi  r24, 64
    mul  r25, r24
    or   r19, r0
    or   r20, r1
    ldi  r24, 32
    mul  r25, r24
    add  r16, r0
    adc  r17, r1
    clr  r1
.Lle4_r12_full:
    ch_add328 14, 18, 2, 6, 0
    rot_a_add_e328 14, 10
    rjmp .Lle4_r13_with_k0

.Lle4_fast_l3:                  /* L == 3 (k = 1: rounds 11 and 12 collapsed) */
    add  r11, r22
    adc  r12, r1
    adc  r13, r1
    ldi  r24, 64
    mul  r25, r24
    or   r18, r0
    or   r19, r1
    and  r0,  r14               /* r23 = a12Base_0 & ((h&3)<<6) = Ch12 byte-0 delta */
    mov  r23, r0
    ldi  r24, 32
    mul  r25, r24
    add  r15, r0
    adc  r16, r1
    clr  r1
    /* Collapsed Ch12 bytes 2 and 1 (byte 3 and byte 0 base pre-absorbed in r6..9; r2..5 = C12 + K0) */
    ld   r22, X+                /* c13_2 ^ c12_2 (+23) */
    and  r22, r16               /* & a12_2 */
    ld   r0,  X+                /* c12_2 (+24) */
    eor  r22, r0
    ld   r0,  X+                /* c12_1 (+25) */
    mov  r24, r19               /* c13_1 */
    eor  r24, r0
    and  r24, r15               /* & a12_1 */
    eor  r24, r0
    add  r6,  r23
    adc  r7,  r24
    adc  r8,  r22
    adc  r9,  r1
    rot_a_add_e328 14, 10
    rjmp .Lle4_r13_nok0

.Lle4_fast_l4:                  /* L == 4 (k = 0: rounds 11 and 12 collapsed) */
    add  r10, r22
    adc  r11, r1
    adc  r12, r1
    adc  r13, r1
    ldi  r24, 64
    mul  r25, r24
    or   r21, r0
    or   r18, r1
    and  r0,  r17               /* r23 = a12Base_3 & ((h&3)<<6) = Ch12 byte-3 delta */
    mov  r23, r0
    ldi  r24, 32
    mul  r25, r24
    add  r14, r0
    adc  r15, r1
    clr  r1
    /* Collapsed Ch12 bytes 1 and 0 (byte 2 and byte 3 base pre-absorbed in r6..9; r2..5 = C12 + K0) */
    ld   r22, X+                /* c13_1 ^ c12_1 (+23) */
    and  r22, r15               /* & a12_1 */
    ld   r0,  X+                /* c12_1 (+24) */
    eor  r22, r0
    ld   r0,  X+                /* c12_0 (+25) */
    mov  r24, r18               /* c13_0 */
    eor  r24, r0
    and  r24, r14               /* & a12_0 */
    eor  r24, r0
    add  r6,  r24
    adc  r7,  r22
    adc  r8,  r1
    adc  r9,  r23
    rot_a_add_e328 14, 10
    rjmp .Lle4_r13_nok0

.Leval_le4_slow:
    ldi  r30, lo8(ducoActiveBase)
    ldi  r31, hi8(ducoActiveBase)
    .irp reg,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21
        ld r\reg, Z+
    .endr
    andi r24, 7
    cpi  r24, 4
    breq .Ladd_u_l4
    cpi  r24, 3
    breq .Ladd_u_l3
    cpi  r24, 2
    breq .Ladd_u_l2
    add  r21, r25
    rjmp .Lle4_r11_slow
.Ladd_u_l2:
    add  r20, r25
    adc  r21, r1
    rjmp .Lle4_r11_slow
.Ladd_u_l3:
    add  r19, r25
    adc  r20, r1
    adc  r21, r1
    rjmp .Lle4_r11_slow
.Ladd_u_l4:
    add  r18, r25
    adc  r19, r1
    adc  r20, r1
    adc  r21, r1
.Lle4_r11_slow:
    ch_add328 18, 2, 6, 10, 0
    rot_a_add_e328 18, 14
    ch_add328 14, 18, 2, 6, 1
    rot_a_add_e328 14, 10
.Lle4_r13_with_k0:
    ch_add328 10, 14, 18, 2, 1
    rot_a_add_e328 10, 6
    rjmp .Lle4_r14_15

.Lle4_r13_nok0:
    ch_add328 10, 14, 18, 2, 0
    rot_a_add_e328 10, 6

.Lle4_r14_15:
    ch_add328 6, 10, 14, 18, 2
    rot_a_add_e328 6, 2

    ch_add328 2, 6, 10, 14, 0
    rot_a_add_e328 2, 18

    ldi  r30, lo8(ducoW + 64)
    ldi  r31, hi8(ducoW + 64)
    load_w_add328 14
    ch_add328 18, 2, 6, 10, 0
    rot_a_add_e328 18, 14

    load_w_add328 10
    ch_add328 14, 18, 2, 6, 1
    rot_a_add_e328 14, 10

    load_w_add328 6
    ch_add328 10, 14, 18, 2, 0
    rot_a_add_e328 10, 6

    load_w_add328 2
    par_nok_add328 6, 10, 14, 18
    rot_a_add_e328 6, 2

    load_w_add328 18
    par_k_add328 2, 6, 10, 14, 0x6ed9eba1
    rot_a_add_e328 2, 18

    load_w_add328 14
    par_nok_add328 18, 2, 6, 10
    rot_a_add_e328 18, 14

    load_w_add328 10
    par_nok_add328 14, 18, 2, 6
    rot_a_add_e328 14, 10

    load_w_add328 6
    par_k_add328 10, 14, 18, 2, 0x6ed9eba1
    rot_a_add_e328 10, 6

    load_w_add328 2
    par_nok_add328 6, 10, 14, 18
    rot_a_add_e328 6, 2

    load_w_add328 18
    par_k_add328 2, 6, 10, 14, 0x6ed9eba1
    rot_a_add_e328 2, 18

    load_w_add328 14
    par_k_add328 18, 2, 6, 10, 0x6ed9eba1
    rot_a_add_e328 18, 14

    load_w_add328 10
    par_nok_add328 14, 18, 2, 6
    rot_a_add_e328 14, 10

    load_w_add328 6
    par_k_add328 10, 14, 18, 2, 0x6ed9eba1
    rot_a_add_e328 10, 6

    load_w_add328 2
    par_k_add328 6, 10, 14, 18, 0x6ed9eba1
    rot_a_add_e328 6, 2

    load_w_add328 18
    par_nok_add328 2, 6, 10, 14
    rot_a_add_e328 2, 18

    load_w_add328 14
    par_k_add328 18, 2, 6, 10, 0x6ed9eba1
    rot_a_add_e328 18, 14

    load_w_add328 10
    par_k_add328 14, 18, 2, 6, 0x6ed9eba1
    rot_a_add_e328 14, 10

.Lrounds_33_69:
    par_step328 0x6ed9eba1, 10, 14, 18,  2,  6
    par_step328 0x6ed9eba1,  6, 10, 14, 18,  2
    par_step328 0x6ed9eba1,  2,  6, 10, 14, 18
    par_step328 0x6ed9eba1, 18,  2,  6, 10, 14
    par_step328 0x6ed9eba1, 14, 18,  2,  6, 10
    par_step328 0x6ed9eba1, 10, 14, 18,  2,  6

    maj_step328  6, 10, 14, 18,  2
    five_maj328
    five_maj328
    five_maj328
    maj_step328  2,  6, 10, 14, 18
    maj_step328 18,  2,  6, 10, 14
    maj_step328 14, 18,  2,  6, 10
    maj_step328 10, 14, 18,  2,  6

    par_step328 0xca62c1d6,  6, 10, 14, 18,  2
    five_par328 0xca62c1d6
    par_step328 0xca62c1d6,  2,  6, 10, 14, 18
    par_step328 0xca62c1d6, 18,  2,  6, 10, 14
    par_step328 0xca62c1d6, 14, 18,  2,  6, 10
    par_step328 0xca62c1d6, 10, 14, 18,  2,  6

    load_w_add328 2
    mov  r27, r6
    eor  r27, r10
    eor  r27, r14
    subi r27, lo8(-0xca62c1d6)
    add  r27, r18
    rot_a_add_e328 6, 2

    /* Zero-carry 64-byte-aligned ducoDecTail lookup */
    ldi  r26, 32
    mul  r2,  r26
    mov  r22, r0
    mul  r5,  r26
    or   r22, r1
    clr  r1
    in   r30, _SFR_IO_ADDR(GPIOR1)
    lsl  r30
    lsl  r30
    ori  r30, lo8(ducoDecTail)
    ldi  r31, hi8(ducoDecTail)
    ld   r0,  Z+
    add  r22, r0
    add  r22, r27
    lsr  r22
    lsr  r22
    ld   r24, Z+
    ld   r25, Z+
    sbrc r25, 7
    rjmp .Lsplit_r70_chk
    sub  r24, r22
    andi r24, 0x3F
    cp   r24, r25
    brlo .Ltail_r70_hit

.Lafter_cand_miss:
    in   r22, _SFR_IO_ADDR(GPIOR0)
    subi r22, ST_MINING
    ret

.Lsplit_r70_chk:
    sub  r24, r22
    andi r24, 0x3F
    cpi  r24, 4
    brlo .Ltail_r70_hit
    sub  r25, r22
    andi r25, 0x3F
    cpi  r25, 4
    brsh .Lafter_cand_miss

.Ltail_r70_hit:
    ld   r26, Z
    sts  ducoTailBlk + 15, r26

    movw r22, r6
    movw r24, r8
    lsl  r22
    rol  r23
    rol  r24
    rol  r25
    adc  r22, r1
    lsl  r22
    rol  r23
    rol  r24
    rol  r25
    adc  r22, r1
    .irp i,0,1,2,3
        eor 22+\i, 10+\i
        eor 22+\i, 14+\i
    .endr
    subi r22, lo8(-0xca62c1d6)
    sbci r23, hi8(-0xca62c1d6)
    sbci r24, hlo8(-0xca62c1d6)
    sbci r25, hhi8(-0xca62c1d6)
    add  r18, r22
    adc  r19, r23
    adc  r20, r24
    adc  r21, r25

    ldi  r30, lo8(ducoW + 216)
    ldi  r31, hi8(ducoW + 216)
    ldi  r27, 3
    rcall .Lexpand_z_loop

    ldi  r30, lo8(ducoW + 280)
    ldi  r31, hi8(ducoW + 280)
    par_step328 0xca62c1d6,  2,  6, 10, 14, 18
    par_step328 0xca62c1d6, 18,  2,  6, 10, 14

    ldi  r26, 32
    mul  r14, r26
    mov  r22, r0
    mul  r17, r26
    or   r22, r1
    clr  r1
    ld   r0, Z
    add  r22, r0
    add  r22, r10
    lsr  r22
    lsr  r22
    lds  r0, ducoTailBlk + 15
    eor  r22, r0
    andi r22, 0x3F
    breq .Ltail_stage_b
    rjmp .Lafter_cand_miss

.Ltail_stage_b:
    ldi  r30, lo8(ducoW + 228)
    ldi  r31, hi8(ducoW + 228)
    ldi  r27, 7
    rcall .Lexpand_z_loop

    ldi  r30, lo8(ducoW + 288)
    ldi  r31, hi8(ducoW + 288)
    ldi  r27, 4
    rcall .Lpar_k3_n_steps

    lds  r0, ducoTargetState + 0
    cp   r14, r0
    lds  r0, ducoTargetState + 1
    cpc  r15, r0
    lds  r0, ducoTargetState + 2
    cpc  r16, r0
    lds  r0, ducoTargetState + 3
    cpc  r17, r0
    breq 1f
    rjmp .Lafter_cand_miss

1:  ldi  r27, 4
    rcall .Lpar_k3_n_steps

    ldi  r26, lo8(ducoTargetState + 4)
    ldi  r27, hi8(ducoTargetState + 4)
    ldi  r30, 10
    clr  r31
2:  sbiw r30, 4
    ldi  r23, 4
3:  ld   r0, X+
    ld   r22, Z+
    cp   r0, r22
    brne .La76_false_pos
    dec  r23
    brne 3b
    sbiw r30, 4
    cpi  r30, 2
    brne 4f
    ldi  r30, 22
4:  cpi  r30, 14
    brne 2b

    ldi  r22, HIT_MARKER
    tst  r22
    ret
.La76_false_pos:
    rjmp .Lafter_cand_miss

.Lpar_k3_n_steps:
    par_step328 0xca62c1d6, 14, 18,  2,  6, 10
    movw r22, r10
    movw r24, r12
    movw r10, r6
    movw r12, r8
    movw r6,  r2
    movw r8,  r4
    movw r2,  r18
    movw r4,  r20
    movw r18, r14
    movw r20, r16
    movw r14, r22
    movw r16, r24
    dec  r27
    brne .Lpar_k3_n_steps
    ret

.Lstep4_1:
    ldi  r30, lo8(ducoTailBlk + 8)
    ldi  r31, hi8(ducoTailBlk + 8)
    ldd  r0, Z+0
    ldi  r24, 0xc0
    eor  r0, r24
    std  Z+0, r0
    ldd  r0, Z+3
    ldi  r24, 0x40
    eor  r0, r24
    std  Z+3, r0
    ldd  r0, Z+4
    ldi  r24, 0x80
    eor  r0, r24
    std  Z+4, r0
    jmp  .Lpatch4_1

.Lstep4_2:
    ldi  r30, lo8(ducoTailBlk + 8)
    ldi  r31, hi8(ducoTailBlk + 8)
    ldi  r24, 0x80
    ldd  r0, Z+0
    eor  r0, r24
    std  Z+0, r0
    ldd  r0, Z+3
    eor  r0, r24
    std  Z+3, r0
    jmp  .Lpatch4_2

.Lstep12_units_delta:
    in   r20, _SFR_IO_ADDR(GPIOR2)
    andi r20, 7
    dec  r20
    push r20
    push r22
    rcall .Lapply_tail7_comp
    rcall .Lrecompute_next_12_tail
    pop  r22
    pop  r20
    cpi  r20, 1
    brne 0f
    rjmp .Lpos1_dispatch
0:  rjmp .Lpos0_dispatch

/* Unified schedule and tail delta dispatcher across all decimal positions (pos = 0..4)
 * and all 4-bit Gray/carry masks (r22 in {1, 2, 4, 8, 3, 7, 15, 9}):
 *   - pos == 3: inline 3-byte tail XOR + fixed-address .Lpatch4_*
 *   - pos == 2: inline 1..2-byte tail XOR + shared-body .Lpatch3_* (+1 byte offset)
 *   - pos == 1: 7-byte Flash tail XOR + shared-body .Lpatch2_* (+2 byte offset with wrap)
 *   - pos == 0: 7-byte Flash tail XOR + bitwise basis composition over .Lpatch0_{1,2,4,8}
 *   - pos == 4: 7-byte Flash tail XOR + bitwise basis composition over .Lpatch5_{1,2,4,8} (partial <9 tail) */
.Lapply_pos_diff_fast:
    cpi  r20, 3
    brne 0f
    rjmp .Lpos3_fast
0:  cpi  r20, 2
    brne 0f
    rjmp .Lpos2_fast
0:  cpi  r20, 1
    brne 0f
    rjmp .Lpos1_tail_and_patch
0:  cpi  r20, 4
    brne 1f
    rjmp .Lpos4_tail_and_patch
1:
    /* pos == 0 */
    push r22
    rcall .Lapply_tail7_comp
    pop  r22
.Lpos0_dispatch:
    mov  r2, r22
    sbrc r2, 0
    call .Lpatch0_1
    sbrc r2, 1
    call .Lpatch0_2
    sbrc r2, 2
    call .Lpatch0_4
    sbrc r2, 3
    jmp  .Lpatch0_8
    ret

.Lpos2_fast:
    lds  r0, ducoTailBlk + 14
    eor  r0, r22
    sts  ducoTailBlk + 14, r0
    sbrs r22, 3
    rjmp .Lpos2_dispatch
    lds  r0, ducoTailBlk + 12
    ldi  r24, 0x01
    eor  r0, r24
    sts  ducoTailBlk + 12, r0
.Lpos2_dispatch:
    cpi  r22, 1
    brne 1f
    jmp  .Lpatch3_1
1:  cpi  r22, 2
    brne 2f
    jmp  .Lpatch3_2
2:  cpi  r22, 4
    brne 3f
    jmp  .Lpatch3_4
3:  cpi  r22, 8
    brne 4f
    jmp  .Lpatch3_8
4:  cpi  r22, 3
    brne 5f
    jmp  .Lpatch3_3
5:  cpi  r22, 7
    brne 6f
    jmp  .Lpatch3_7
6:  cpi  r22, 15
    brne 7f
    jmp  .Lpatch3_15
7:  jmp  .Lpatch3_9

.Lpos1_tail_and_patch:
    push r22
    rcall .Lapply_tail7_comp
    pop  r22
.Lpos1_dispatch:
    cpi  r22, 1
    brne 1f
    jmp  .Lpatch2_1
1:  cpi  r22, 2
    brne 2f
    jmp  .Lpatch2_2
2:  cpi  r22, 4
    brne 3f
    jmp  .Lpatch2_4
3:  cpi  r22, 8
    brne 4f
    jmp  .Lpatch2_8
4:  cpi  r22, 3
    brne 5f
    jmp  .Lpatch2_3
5:  cpi  r22, 7
    brne 6f
    jmp  .Lpatch2_7
6:  cpi  r22, 15
    brne 7f
    jmp  .Lpatch2_15
7:  jmp  .Lpatch2_9

.Lpos4_tail_and_patch:
    push r22
    rcall .Lapply_tail7_comp
    pop  r22
    mov  r2, r22
    sbrc r2, 0
    call .Lpatch5_1
    sbrc r2, 1
    call .Lpatch5_2
    sbrc r2, 2
    call .Lpatch5_4
    sbrc r2, 3
    jmp  .Lpatch5_8
    ret

.Lpos3_fast:
    cpi  r22, 1
    brne 0f
    rjmp .Lstep4_1
0:  cpi  r22, 2
    brne 0f
    rjmp .Lstep4_2
0:  cpi  r22, 4
    brne 1f
    jmp  .Lpatch4_4
1:  cpi  r22, 8
    brne 2f
    jmp  .Lpatch4_8
2:  ldi  r30, lo8(ducoTailBlk + 8)
    ldi  r31, hi8(ducoTailBlk + 8)
    cpi  r22, 9
    breq .Lpos3_d9
    /* diff in (3, 7, 15): tail7(3, diff) is [0x40, 0, 0, 0xc0, 0x80, 0, 0] */
    ldd  r0, Z+0
    ldi  r24, 0x40
    eor  r0, r24
    std  Z+0, r0
    ldd  r0, Z+3
    ldi  r24, 0xc0
    eor  r0, r24
    std  Z+3, r0
    ldd  r0, Z+4
    ldi  r24, 0x80
    eor  r0, r24
    std  Z+4, r0
    cpi  r22, 3
    brne 3f
    jmp  .Lpatch4_3
3:  cpi  r22, 7
    brne 4f
    jmp  .Lpatch4_7
4:  jmp  .Lpatch4_15

.Lpos3_d9:
    /* diff == 9: tail7(3, 9) is [0xc0, 0, 0, 0x40, 0x80, 0, 0] */
    ldd  r0, Z+0
    ldi  r24, 0xc0
    eor  r0, r24
    std  Z+0, r0
    ldd  r0, Z+3
    ldi  r24, 0x40
    eor  r0, r24
    std  Z+3, r0
    ldd  r0, Z+4
    ldi  r24, 0x80
    eor  r0, r24
    std  Z+4, r0
    jmp  .Lpatch4_9

.Lapply_tail7_comp:
    clr  r24
    cpi  r22, 1
    breq 8f
    inc  r24
    cpi  r22, 2
    breq 8f
    inc  r24
    cpi  r22, 4
    breq 8f
    inc  r24
    cpi  r22, 8
    breq 8f
    inc  r24
    cpi  r22, 3
    breq 8f
    inc  r24
    cpi  r22, 7
    breq 8f
    inc  r24
    cpi  r22, 15
    breq 8f
    inc  r24
8:  lsl  r20
    lsl  r20
    lsl  r20
    add  r20, r24
    ldi  r25, 7
    mul  r20, r25
    movw r30, r0
    clr  r1
    ldi  r24, lo8(.Ltail7_flash + LGT_FLASH_OFF)
    ldi  r25, hi8(.Ltail7_flash + LGT_FLASH_OFF)
    add  r30, r24
    adc  r31, r25
    ldi  r28, lo8(ducoTailBlk + 8)
    ldi  r29, hi8(ducoTailBlk + 8)
    .irp k,0,1,2,3,4,5,6
        flash_ld_z r0
        ldd  r24, Y+\k
        eor  r24, r0
        std  Y+\k, r24
    .endr
    ret

/* --------------------------------------------------------------------------
 * Inlined register-based L == 5 Gray decade tail precomputer
 * -------------------------------------------------------------------------- */
.Lprecompute_gray5_tail:
    ldi  r26, lo8(ducoTailBlk)
    ldi  r27, hi8(ducoTailBlk)
    .irp reg,2,3,4,5,6,7,8,9, 10,11,12,13,14,15,16
        ld r\reg, X+
    .endr
    ldi  r26, 4
    ldi  r27, 10
    ldi  r29, hi8(ducoDecTail)

.Lgray5_loop:
    mov  r23, r2
    sub  r23, r15
    mov  r25, r4
    eor  r25, r23
    mov  r0,  r5
    sub  r0,  r25
    sub  r0,  r14
    mov  r25, r0
    mov  r18, r6
    eor  r18, r23
    eor  r18, r25
    mov  r0,  r7
    sub  r0,  r18
    sub  r0,  r13
    mov  r18, r0
    mov  r19, r3
    sub  r19, r16

    /* Inlined MUL X75 bound calculation */
    mul  r23, r26
    mov  r20, r0
    mul  r19, r26
    or   r20, r1
    mov  r21, r23
    lsr  r21
    mov  r21, r19
    ror  r21
    eor  r20, r25
    eor  r20, r18
    mov  r24, r8
    sub  r24, r20
    sub  r24, r12
    mov  r20, r25
    lsl  r20
    lsl  r20
    eor  r24, r18
    andi r24, 0xFC
    eor  r20, r24
    mov  r24, r9
    sub  r24, r21
    sub  r24, r20
    sub  r24, r11

    ldi  r25, 4
    sbrc r19, 0
    rjmp .Lg5_store
    mov  r20, r19
    andi r20, 0x3F
    breq .Lg5_split
    inc  r24
    ldi  r25, 5
.Lg5_store:
    flash_ld_z r28
    ori  r28, lo8(ducoDecTail)
    st   Y+, r10
    st   Y+, r24
    st   Y+, r25
    st   Y,  r18
    dec  r27
    breq .Lg5_done
    .irp reg,10,11,12,13,14,15,16
        flash_ld_z r0
        eor r\reg, r0
    .endr
    rjmp .Lgray5_loop

.Lg5_split:
    mov  r22, r24
    dec  r19
    rcall .Lcalc_x75_reg
    mov  r25, r24
    ori  r25, 0x80
    mov  r24, r22
    rjmp .Lg5_store

.Lg5_done:
    clr  r1
    ret

/* Algebraic L == 3 (100..999) decade tail precomputer:
 * e79_0 is invariant across the decade; e78_0 and e77_0 change only at u == 8. */
.Lprecompute_l3_tail:
    ldi  r26, lo8(ducoTailBlk)
    ldi  r27, hi8(ducoTailBlk)
    .irp reg,2,3,4,5,6,7,8,9, 10,11,12,13,14,15,16
        ld r\reg, X+
    .endr
    /* Recover canonical w79_3(0) in r16 (since GPIOR1 in (0, 4)) */
    in   r0, _SFR_IO_ADDR(GPIOR1)
    eor  r16, r0
    mov  r23, r2
    sub  r23, r15               /* invariant e79_0 across u = 0..9 */
    ldi  r26, 4
    ldi  r28, lo8(ducoDecTail)
    ldi  r29, hi8(ducoDecTail)

    /* Compute e78_0 (r25) and e77_0 (r18) once for u = 0..7 */
    mov  r25, r4
    eor  r25, r23
    mov  r0,  r5
    sub  r0,  r25
    sub  r0,  r14
    mov  r25, r0
    mov  r18, r6
    eor  r18, r23
    eor  r18, r25
    mov  r0,  r7
    sub  r0,  r18
    sub  r0,  r13
    mov  r18, r0

    clr  r27
.Ll3_loop:
    mov  r0,  r16
    eor  r0,  r27               /* w79_3(u) = w79_3(0) ^ u */
    mov  r19, r3
    sub  r19, r0                /* e79_3(u) */

    mul  r23, r26
    mov  r20, r0
    mul  r19, r26
    or   r20, r1
    mov  r21, r23
    lsr  r21
    mov  r21, r19
    ror  r21
    eor  r20, r25
    eor  r20, r18
    mov  r24, r8
    sub  r24, r20
    sub  r24, r12
    mov  r20, r25
    lsl  r20
    lsl  r20
    eor  r24, r18
    andi r24, 0xFC
    eor  r20, r24
    mov  r24, r9
    sub  r24, r21
    sub  r24, r20
    sub  r24, r11

    ldi  r20, 4
    sbrc r19, 0
    rjmp .Ll3_store
    mov  r21, r19
    andi r21, 0x3F
    breq .Ll3_split
    inc  r24
    ldi  r20, 5
.Ll3_store:
    st   Y+, r10
    st   Y+, r24
    st   Y+, r20
    st   Y+, r18
    inc  r27
    cpi  r27, 8
    brne 1f
    /* At u == 8: flip bit 0 of w78_0 (r14) and update e78_0 (r25) and e77_0 (r18) */
    ldi  r20, 1
    eor  r14, r20
    mov  r25, r4
    eor  r25, r23
    mov  r0,  r5
    sub  r0,  r25
    sub  r0,  r14
    mov  r25, r0
    mov  r18, r6
    eor  r18, r23
    eor  r18, r25
    mov  r0,  r7
    sub  r0,  r18
    sub  r0,  r13
    mov  r18, r0
    rjmp .Ll3_loop
1:  cpi  r27, 10
    breq 2f
    rjmp .Ll3_loop
2:
    clr  r1
    ret

.Ll3_split:
    mov  r22, r24
    dec  r19
    rcall .Lcalc_x75_reg
    mov  r20, r24
    ori  r20, 0x80
    mov  r24, r22
    rjmp .Ll3_store

.Leval_reg_tail_entry:
    mov  r23, r2
    sub  r23, r15
    mov  r25, r4
    eor  r25, r23
    mov  r0,  r5
    sub  r0,  r25
    sub  r0,  r14
    mov  r25, r0
    mov  r18, r6
    eor  r18, r23
    eor  r18, r25
    mov  r0,  r7
    sub  r0,  r18
    sub  r0,  r13
    mov  r18, r0
    mov  r19, r3
    sub  r19, r16

    rcall .Lcalc_x75_reg
    ldi  r25, 4
    sbrc r19, 0
    rjmp .Lreg_tail_done
    mov  r20, r19
    andi r20, 0x3F
    breq .Lreg_tail_split
    inc  r24
    ldi  r25, 5
.Lreg_tail_done:
    clr  r1
    ret
.Lreg_tail_split:
    mov  r22, r24
    dec  r19
    rcall .Lcalc_x75_reg
    clr  r1
    mov  r25, r24
    ori  r25, 0x80
    mov  r24, r22
    ret

.Lcalc_x75_reg:
    mul  r23, r26
    mov  r20, r0
    mul  r19, r26
    or   r20, r1
    mov  r21, r23
    lsr  r21
    mov  r21, r19
    ror  r21
    eor  r20, r25
    eor  r20, r18
    mov  r24, r8
    sub  r24, r20
    sub  r24, r12
    mov  r20, r25
    lsl  r20
    lsl  r20
    eor  r24, r18
    andi r24, 0xFC
    eor  r20, r24
    mov  r24, r9
    sub  r24, r21
    sub  r24, r20
    sub  r24, r11
    ret

.Lrecompute_single_u_tail:
    in   r28, _SFR_IO_ADDR(GPIOR1)
    rjmp .Lrecompute_slot_r28
.Lrecompute_next_12_tail:
    in   r28, _SFR_IO_ADDR(GPIOR1)
    eor  r28, r22
.Lrecompute_slot_r28:
    lsl  r28
    lsl  r28
    ori  r28, lo8(ducoDecTail)
    ldi  r29, hi8(ducoDecTail)
    ldi  r26, lo8(ducoTailBlk)
    ldi  r27, hi8(ducoTailBlk)
    .irp reg,2,3,4,5,6,7,8,9, 10,11,12,13,14,15,16
        ld r\reg, X+
    .endr
    ldi  r26, 4
    rcall .Leval_reg_tail_entry
    st   Y+, r10
    st   Y+, r24
    st   Y+, r25
    st   Y,  r18
    ret

/* --------------------------------------------------------------------------
 * Decade base refreshers (sets GPIOR2 bit 7 when the decade is carry-free)
 * -------------------------------------------------------------------------- */
.Lrefresh_decade_base:
    in   r18, _SFR_IO_ADDR(GPIOR2)
    andi r18, 7
    out  _SFR_IO_ADDR(GPIOR2), r18
    cpi  r18, 5
    brne 0f
    rjmp .Lrefresh_dec_len5
0:
    ldi  r30, lo8(ducoR10Base + 16)
    ldi  r31, hi8(ducoR10Base + 16)
    ldi  r28, lo8(ducoW + 40)
    ldi  r29, hi8(ducoW + 40)
    ldi  r26, lo8(ducoActiveBase + 16)
    ldi  r27, hi8(ducoActiveBase + 16)
    ld   r18, Z+
    ld   r0,  Y+
    add  r18, r0
    st   X+,  r18
    ld   r19, Z+
    ld   r0,  Y+
    adc  r19, r0
    st   X+,  r19
    ld   r20, Z+
    ld   r0,  Y+
    adc  r20, r0
    st   X+,  r20
    ld   r21, Z+
    ld   r0,  Y+
    adc  r21, r0
    st   X+,  r21

    in   r24, _SFR_IO_ADDR(GPIOR2)
    cpi  r24, 1
    breq .Lle4_prep_l1
    cpi  r24, 2
    breq .Lle4_prep_l2
    cpi  r24, 3
    breq .Lle4_prep_l3

    /* L == 4 (k = 0: r18) */
    cpi  r18, 247
    brlo 1f
    rjmp .Lle4_refresh_tail
1:  mov  r25, r18
    clr  r18
    lds  r22, ducoR10Base + 0
    lds  r23, ducoR10Base + 4
    rjmp .Lle4_build_common

.Lle4_prep_l3:
    cpi  r19, 247
    brlo 1f
    rjmp .Lle4_refresh_tail
1:  mov  r25, r19
    clr  r19
    lds  r22, ducoR10Base + 1
    lds  r23, ducoR10Base + 5
    rjmp .Lle4_build_common

.Lle4_prep_l2:
    cpi  r20, 247
    brlo 1f
    rjmp .Lle4_refresh_tail
1:  mov  r25, r20
    clr  r20
    lds  r22, ducoR10Base + 2
    lds  r23, ducoR10Base + 6
    rjmp .Lle4_build_common

.Lle4_prep_l1:
    mov  r25, r21
    clr  r21
    lds  r22, ducoR10Base + 3
    lds  r23, ducoR10Base + 7

.Lle4_build_common:
    eor  r22, r23
    sts  ducoDecLe4Fast + 20, r25
    sts  ducoDecLe4Fast + 21, r22
    sts  ducoDecLe4Fast + 22, r23
    sts  ducoLe4Mode, r24

    ldi  r30, lo8(ducoActiveBase)
    ldi  r31, hi8(ducoActiveBase)
    .irp reg,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17
        ld r\reg, Z+
    .endr
    /* Compute e13_k0 = D12 + K0 in r22..25 before masking byte k of D12 */
    movw r22, r6
    movw r24, r8
    subi r22, lo8(-0x5a827999)
    sbci r23, hi8(-0x5a827999)
    sbci r24, hlo8(-0x5a827999)
    sbci r25, hhi8(-0x5a827999)
    ldi  r28, lo8(ducoDecLe4Fast + 4)
    ldi  r29, hi8(ducoDecLe4Fast + 4)
    .irp reg,22,23,24,25
        st Y+, r\reg
    .endr

    lds  r24, ducoLe4Mode
    cpi  r24, 4
    brne 1f
    clr  r6
1:  cpi  r24, 3
    brne 2f
    clr  r7
2:  cpi  r24, 2
    brne 3f
    clr  r8
3:  cpi  r24, 1
    brne 4f
    clr  r9
4:  ch_add328 18, 2, 6, 10, 0
    rot_a_add_e328 18, 14
    ldi  r28, lo8(ducoDecLe4Fast + 8)
    ldi  r29, hi8(ducoDecLe4Fast + 8)
    .irp reg,10,11,12,13, 14,15,16,17, 18,19,20,21
        st Y+, r\reg
    .endr

    /* Register state: r2..5 = C12, r14..17 = a12Base, r18..21 = c13Base */
    lds  r24, ducoLe4Mode
    cpi  r24, 3
    brsh .Lle4_check_r12_collapse

    /* L == 1 or L == 2: store raw C12 at +0..3 and enable fast R11 flag */
    ldi  r28, lo8(ducoDecLe4Fast)
    ldi  r29, hi8(ducoDecLe4Fast)
    .irp reg,2,3,4,5
        st Y+, r\reg
    .endr
    rjmp .Lle4_enable_fast

.Lle4_check_r12_collapse:
    /* Check 16-bit carry-free condition on a12Base + ((a11ByteK + 9) << 5) */
    lds  r25, ducoDecLe4Fast + 20
    subi r25, lo8(-9)
    ldi  r22, 32
    mul  r25, r22               /* r1:r0 = (a11ByteK + 9) << 5 */
    movw r22, r0
    clr  r1
    cpi  r24, 4
    breq .Lle4_chk_l4

    /* L == 3: check (r16:r15) + (r23:r22) <= 0xFFFF */
    add  r22, r15
    adc  r23, r16
    brcc 0f
    rjmp .Lle4_refresh_tail
0:
    /* Carry-free L == 3 decade: store Ch12 constants and accumulate e13FastBase
     * (+23 = c13_2 ^ c12_2, +24 = c12_2, +25 = c12_1) */
    mov  r22, r20
    eor  r22, r4
    sts  ducoDecLe4Fast + 23, r22
    sts  ducoDecLe4Fast + 24, r4
    sts  ducoDecLe4Fast + 25, r3
    /* ch12_0b = ((r18 ^ r2) & r14) ^ r2; ch12_3 = ((r21 ^ r5) & r17) ^ r5 */
    mov  r22, r18
    eor  r22, r2
    and  r22, r14
    eor  r22, r2
    mov  r25, r21
    eor  r25, r5
    and  r25, r17
    eor  r25, r5
    lds  r6, ducoDecLe4Fast + 4
    lds  r7, ducoDecLe4Fast + 5
    lds  r8, ducoDecLe4Fast + 6
    lds  r9, ducoDecLe4Fast + 7
    add  r6, r22
    adc  r7, r1
    adc  r8, r1
    adc  r9, r25
    rjmp .Lle4_store_r12_fast

.Lle4_chk_l4:
    /* L == 4: check (r15:r14) + (r23:r22) <= 0xFFFF */
    add  r22, r14
    adc  r23, r15
    brcc 0f
    rjmp .Lle4_refresh_tail
0:
    /* Carry-free L == 4 decade: store Ch12 constants and accumulate e13FastBase
     * (+23 = c13_1 ^ c12_1, +24 = c12_1, +25 = c12_0) */
    mov  r22, r19
    eor  r22, r3
    sts  ducoDecLe4Fast + 23, r22
    sts  ducoDecLe4Fast + 24, r3
    sts  ducoDecLe4Fast + 25, r2
    /* ch12_2 = ((r20 ^ r4) & r16) ^ r4; ch12_3b = ((r21 ^ r5) & r17) ^ r5 */
    mov  r24, r20
    eor  r24, r4
    and  r24, r16
    eor  r24, r4
    mov  r25, r21
    eor  r25, r5
    and  r25, r17
    eor  r25, r5
    lds  r6, ducoDecLe4Fast + 4
    lds  r7, ducoDecLe4Fast + 5
    lds  r8, ducoDecLe4Fast + 6
    lds  r9, ducoDecLe4Fast + 7
    add  r8, r24
    adc  r9, r25

.Lle4_store_r12_fast:
    /* Store C12 + K0 at +0..3 and e13FastBase at +4..7 */
    movw r22, r2
    movw r24, r4
    subi r22, lo8(-0x5a827999)
    sbci r23, hi8(-0x5a827999)
    sbci r24, hlo8(-0x5a827999)
    sbci r25, hhi8(-0x5a827999)
    ldi  r28, lo8(ducoDecLe4Fast)
    ldi  r29, hi8(ducoDecLe4Fast)
    .irp reg,22,23,24,25, 6,7,8,9
        st Y+, r\reg
    .endr

.Lle4_enable_fast:
    in   r24, _SFR_IO_ADDR(GPIOR2)
    ori  r24, 0x80
    out  _SFR_IO_ADDR(GPIOR2), r24

.Lle4_refresh_tail:
    in   r24, _SFR_IO_ADDR(GPIOR2)
    andi r24, 7
    cpi  r24, 4
    breq .Lle4_tail_l4
    cpi  r24, 3
    brne 1f
    rjmp .Lprecompute_l3_tail
1:  rjmp .Lrecompute_single_u_tail

.Lle4_tail_l4:
    ldi  r26, lo8(ducoTailBlk)
    ldi  r27, hi8(ducoTailBlk)
    .irp reg,2,3,4,5,6,7,8,9, 10,11,12,13,14,15,16
        ld r\reg, X+
    .endr
    ldi  r26, 4
    rcall .Leval_reg_tail_entry
    in   r19, _SFR_IO_ADDR(GPIOR1)
    lds  r10, ducoTailBlk + 8
    ldi  r20, 0xC0
    sbrc r19, 0
    eor  r10, r20
    ldi  r20, 0x80
    sbrc r19, 1
    eor  r10, r20
    ldi  r28, lo8(ducoDecTail)
    ldi  r29, hi8(ducoDecTail)
    clr  r19
2:  mov  r0,  r10
    ldi  r20, 0xC0
    sbrc r19, 0
    eor  r0,  r20
    ldi  r20, 0x80
    sbrc r19, 1
    eor  r0,  r20
    st   Y+, r0
    st   Y+, r24
    st   Y+, r25
    st   Y+, r18
    inc  r19
    cpi  r19, 10
    brne 2b
    ret

.Lrefresh_dec_len5:
    ldi  r30, lo8(ducoW + 72)
    ldi  r31, hi8(ducoW + 72)
    ldi  r28, lo8(ducoDecadeWK)
    ldi  r29, hi8(ducoDecadeWK)
    copy_fold_z_to_y  0, 0x5a827999
    copy_fold_z_to_y 12, 0x6ed9eba1
    copy_fold_z_to_y 24, 0x6ed9eba1
    copy_fold_z_to_y 32, 0x6ed9eba1
    copy_fold_z_to_y 44, 0x6ed9eba1
    copy_fold_z_to_y 56, 0x6ed9eba1

    ldi  r30, lo8(ducoR10Base)
    ldi  r31, hi8(ducoR10Base)
    .irp reg,2,3,4,5, 6,7,8,9
        ld r\reg, Z+
    .endr
    adiw r30, 4
    .irp reg,18,19,20,21, 10,11,12,13
        ld r\reg, Z+
    .endr

    ldi  r30, lo8(ducoW + 40)
    ldi  r31, hi8(ducoW + 40)
    ld   r0, Z+
    add  r10, r0
    ld   r0, Z+
    adc  r11, r0
    ld   r0, Z+
    adc  r12, r0
    ld   r0, Z+
    adc  r13, r0

    movw r14, r10
    movw r16, r12
    ror2_328 14
    ldi  r28, lo8(ducoDec5Base + 16)
    ldi  r29, hi8(ducoDec5Base + 16)
    .irp reg,14,15,16,17
        st Y+, r\reg
    .endr
    mov  r22, r17
    eor  r22, r5
    std  Y+1, r22
    sts  ducoDec5Fast + 21, r22
    sts  ducoDec5Fast + 24, r14
    sts  ducoDec5Fast + 25, r17

    movw r22, r14
    movw r24, r16
    subi r22, lo8(-(0x5a827999 + 360))
    sbci r23, hi8(-(0x5a827999 + 360))
    sbci r24, hlo8(-(0x5a827999 + 360))
    sbci r25, hhi8(-(0x5a827999 + 360))
    std  Y+3, r22
    std  Y+4, r23
    std  Y+5, r24
    std  Y+6, r25
    sts  ducoDec5Fast + 16, r22
    sts  ducoDec5Fast + 17, r23
    sts  ducoDec5Fast + 18, r24
    sts  ducoDec5Fast + 19, r25

    ldi  r22, 0x80
    add  r20, r22
    ldi  r22, 0x30
    adc  r21, r22
    movw r22, r14
    movw r24, r16
    mov  r0,  r22
    lsr  r0
    ror  r25
    ror  r24
    ror  r23
    ror  r22
    add  r18, r25
    adc  r19, r22
    adc  r20, r23
    adc  r21, r24
    std  Y+0, r21
    sts  ducoDec5Fast + 20, r21
    clr  r21

    ldi  r30, lo8(ducoR10Base + 8)
    ldi  r31, hi8(ducoR10Base + 8)
    movw r22, r2
    movw r24, r4
    .irp i,0,1,2,3
        eor 22+\i, 6+\i
        and 22+\i, 10+\i
        eor 22+\i, 6+\i
    .endr
    ld   r10, Z+
    add  r10, r22
    ld   r11, Z+
    adc  r11, r23
    ld   r12, Z+
    adc  r12, r24
    ld   r13, Z+
    adc  r13, r25

    movw r22, r14
    movw r24, r16
    .irp i,0,1,2,3
        eor 22+\i, 2+\i
        and 22+\i, 18+\i
        eor 22+\i, 2+\i
    .endr
    clr  r25
    subi r22, lo8(-0x5a827999)
    sbci r23, hi8(-0x5a827999)
    sbci r24, hlo8(-0x5a827999)
    sbci r25, hhi8(-0x5a827999)
    add  r22, r6
    adc  r23, r7
    adc  r24, r8
    adc  r25, r9

    ldi  r28, lo8(ducoDec5Base + 4)
    ldi  r29, hi8(ducoDec5Base + 4)
    .irp reg,22,23,24,25
        st Y+, r\reg
    .endr
    ldi  r26, lo8(ducoDec5Fast + 4)
    ldi  r27, hi8(ducoDec5Fast + 4)
    .irp reg,22,23,24,25
        st X+, r\reg
    .endr

    rot_a_add_e328 18, 10
    .irp reg,10,11,12,13, 18,19,20,21
        st Y+, r\reg
        st X+, r\reg
    .endr

    lds  r22, ducoDec5Fast + 20
    cpi  r22, 247
    brlo 0f
    rjmp .Ld5_refresh_tail
0:
    subi r22, lo8(-9)
    lsr  r22
    lsr  r22
    lsr  r22
    add  r22, r10
    brcc 0f
    rjmp .Ld5_refresh_tail
0:

    mov  r22, r18
    eor  r22, r14
    sts  ducoDec5Fast + 23, r22

    mov  r23, r19
    eor  r23, r15
    and  r23, r11
    eor  r23, r15

    mov  r24, r20
    eor  r24, r16
    and  r24, r12
    eor  r24, r16

    lds  r2, ducoDec5Base + 0
    lds  r3, ducoDec5Base + 1
    lds  r4, ducoDec5Base + 2
    lds  r5, ducoDec5Base + 3
    add  r3, r23
    adc  r4, r24
    adc  r5, r1
    sts  ducoDec5Fast + 0, r2
    sts  ducoDec5Fast + 1, r3
    sts  ducoDec5Fast + 2, r4
    sts  ducoDec5Fast + 3, r5
    ldi  r22, (5 | 0x80)
    out  _SFR_IO_ADDR(GPIOR2), r22

.Ld5_refresh_tail:
    ldi  r30, lo8(.Lgray5_fwd_flash + LGT_FLASH_OFF)
    ldi  r31, hi8(.Lgray5_fwd_flash + LGT_FLASH_OFF)
    in   r18, _SFR_IO_ADDR(GPIOR1)
    tst  r18
    breq 1f
    ldi  r30, lo8(.Lgray5_rev_flash + LGT_FLASH_OFF)
    ldi  r31, hi8(.Lgray5_rev_flash + LGT_FLASH_OFF)
1:  rjmp .Lprecompute_gray5_tail

.Lexpand64_and_fold:
    ldi  r30, lo8(ducoW)
    ldi  r31, hi8(ducoW)
    ldi  r27, 64
    rcall .Lexpand_z_loop

    lds  r0, ducoW + 280
    sts  ducoTailBlk + 8, r0
    lds  r0, ducoW + 300
    sts  ducoTailBlk + 9, r0
    lds  r0, ducoW + 304
    sts  ducoTailBlk + 10, r0
    lds  r0, ducoW + 308
    sts  ducoTailBlk + 11, r0
    lds  r0, ducoW + 312
    sts  ducoTailBlk + 12, r0
    lds  r0, ducoW + 316
    sts  ducoTailBlk + 13, r0
    lds  r0, ducoW + 319
    sts  ducoTailBlk + 14, r0

    ldi  r30, lo8(ducoW + 64)
    ldi  r31, hi8(ducoW + 64)
    fold_z_k  0, 0x5a827999
    fold_z_k  4, 0x5a827999
    fold_z_k 16, 0x6ed9eba1
    fold_z_k 28, 0x6ed9eba1

    in   r18, _SFR_IO_ADDR(GPIOR2)
    andi r18, 7
    cpi  r18, 5
    brne 0f
    ret
0:  fold_z_k 12, 0x5a827999
    fold_z_k 24, 0x6ed9eba1
    fold_z_k 36, 0x6ed9eba1
    fold_z_k 48, 0x6ed9eba1
    fold_z_k 60, 0x6ed9eba1
    ret

.Lexpand_z_loop:
    ld   r22, Z+
    ld   r23, Z+
    ld   r24, Z+
    ld   r25, Z+
    ldd  r0, Z+4
    eor  r22, r0
    ldd  r0, Z+5
    eor  r23, r0
    ldd  r0, Z+6
    eor  r24, r0
    ldd  r0, Z+7
    eor  r25, r0
    ldd  r0, Z+28
    eor  r22, r0
    ldd  r0, Z+29
    eor  r23, r0
    ldd  r0, Z+30
    eor  r24, r0
    ldd  r0, Z+31
    eor  r25, r0
    ldd  r0, Z+48
    eor  r22, r0
    ldd  r0, Z+49
    eor  r23, r0
    ldd  r0, Z+50
    eor  r24, r0
    ldd  r0, Z+51
    eor  r25, r0
    lsl  r22
    rol  r23
    rol  r24
    rol  r25
    adc  r22, r1
    std  Z+60, r22
    std  Z+61, r23
    std  Z+62, r24
    std  Z+63, r25
    dec  r27
    brne .Lexpand_z_loop
    ret

.Lptr_suf_lane:
    mov  r26, r20
    subi r26, lo8(-40)
    ldi  r27, 3
    eor  r26, r27
    clr  r27
    subi r26, lo8(-(ducoW))
    sbci r27, hi8(-(ducoW))
    ret

/* Shared dual-pointer (Y, Z) schedule patchers for decimal positions pos = 3 (.Lpatch4_*),
 * pos = 2 (.Lpatch3_*, +1 byte offset) and pos = 1 (.Lpatch2_*, +2 byte offset with T-flagged
 * -4 byte wrap on the final Z-addressed lane-2 entries). */
.Lpatch2_1:
    set
    ldi  r28, lo8(ducoW + 74)
    ldi  r29, hi8(ducoW + 74)
    ldi  r30, lo8(ducoW + 138)
    ldi  r31, hi8(ducoW + 138)
    rjmp .Lpatch4_1_body
.Lpatch3_1:
    clt
    ldi  r28, lo8(ducoW + 73)
    ldi  r29, hi8(ducoW + 73)
    ldi  r30, lo8(ducoW + 137)
    ldi  r31, hi8(ducoW + 137)
    rjmp .Lpatch4_1_body
.Lpatch4_1:
    clt
    ldi  r28, lo8(ducoW + 72)
    ldi  r29, hi8(ducoW + 72)
    ldi  r30, lo8(ducoW + 136)
    ldi  r31, hi8(ducoW + 136)
.Lpatch4_1_body:
    ldi  r16, 0x0a
    ldd  r0, Y+24
    eor  r0, r16
    std  Y+24, r0
    ldd  r0, Z+57
    eor  r0, r16
    std  Z+57, r0
    ldi  r17, 0x18
    ldd  r0, Y+56
    eor  r0, r17
    std  Y+56, r0
    ldi  r18, 0x28
    ldd  r0, Y+48
    eor  r0, r18
    std  Y+48, r0
    ldi  r19, 0xa0
    ldd  r0, Z+8
    eor  r0, r19
    std  Z+8, r0
    ldi  r20, 0x01
    ldd  r0, Z+21
    eor  r0, r20
    std  Z+21, r0
    ldd  r0, Z+41
    eor  r0, r20
    std  Z+41, r0
    ldd  r0, Z+53
    eor  r0, r20
    std  Z+53, r0
    ldd  r0, Z+61
    eor  r0, r20
    std  Z+61, r0
    ldi  r21, 0x02
    ldd  r0, Y+0
    eor  r0, r21
    std  Y+0, r0
    ldd  r0, Z+33
    eor  r0, r21
    std  Z+33, r0
    ldi  r22, 0x04
    ldd  r0, Y+12
    eor  r0, r22
    std  Y+12, r0
    ldd  r0, Y+44
    eor  r0, r22
    std  Y+44, r0
    ldi  r23, 0x05
    ldd  r0, Z+45
    eor  r0, r23
    std  Z+45, r0
    ldi  r24, 0x06
    ldd  r0, Y+32
    eor  r0, r24
    std  Y+32, r0
    ldi  r25, 0x08
    ldd  r0, Z+0
    eor  r0, r25
    std  Z+0, r0
    ldd  r0, Z+24
    eor  r0, r25
    std  Z+24, r0
    ldi  r26, 0x10
    ldd  r0, Z+4
    eor  r0, r26
    std  Z+4, r0
    ldd  r0, Z+12
    eor  r0, r26
    std  Z+12, r0
    ldd  r0, Z+36
    eor  r0, r26
    std  Z+36, r0
    ldd  r0, Z+44
    eor  r0, r26
    std  Z+44, r0
    ldd  r0, Z+56
    eor  r0, r26
    std  Z+56, r0
    ldd  r0, Z+60
    eor  r0, r26
    std  Z+60, r0
    ldi  r27, 0x14
    ldd  r0, Y+36
    eor  r0, r27
    std  Y+36, r0
    ldi  r16, 0x40
    ldd  r0, Z+20
    eor  r0, r16
    std  Z+20, r0
    ldd  r0, Z+28
    eor  r0, r16
    std  Z+28, r0
    ldi  r17, 0x50
    ldd  r0, Y+60
    eor  r0, r17
    std  Y+60, r0
    ldi  r18, 0x64
    ldd  r0, Z+16
    eor  r0, r18
    std  Z+16, r0
    ldi  r19, 0x88
    ldd  r0, Z+48
    eor  r0, r19
    std  Z+48, r0
    ldi  r23, 0x90
    ldd  r0, Z+40
    eor  r0, r23
    std  Z+40, r0
    ldi  r21, 0x9c
    ldd  r0, Z+32
    eor  r0, r21
    std  Z+32, r0
    subi r28, lo8(-128)
    sbci r29, hi8(-128)
    subi r30, lo8(-80)
    sbci r31, hi8(-80)
    ldd  r0, Y+33
    eor  r0, r25
    std  Y+33, r0
    ldd  r0, Y+20
    eor  r0, r26
    std  Y+20, r0
    ldd  r0, Y+28
    eor  r0, r26
    std  Y+28, r0
    ldd  r0, Z+48
    eor  r0, r26
    std  Z+48, r0
    ldd  r0, Z+53
    eor  r0, r26
    std  Z+53, r0
    ldd  r0, Z+61
    eor  r0, r26
    std  Z+61, r0
    ldd  r0, Y+5
    eor  r0, r27
    std  Y+5, r0
    ldd  r0, Y+53
    eor  r0, r16
    std  Y+53, r0
    ldd  r0, Y+61
    eor  r0, r16
    std  Y+61, r0
    ldd  r0, Y+12
    eor  r0, r17
    std  Y+12, r0
    ldd  r0, Y+36
    eor  r0, r17
    std  Y+36, r0
    ldd  r0, Y+44
    eor  r0, r17
    std  Y+44, r0
    ldd  r0, Y+49
    eor  r0, r18
    std  Y+49, r0
    ldd  r0, Y+8
    eor  r0, r19
    std  Y+8, r0
    ldd  r0, Z+57
    eor  r0, r23
    std  Z+57, r0
    ldd  r0, Z+49
    eor  r0, r21
    std  Z+49, r0
    ldd  r0, Y+21
    eor  r0, r20
    std  Y+21, r0
    ldd  r0, Y+13
    eor  r0, r22
    std  Y+13, r0
    ldd  r0, Y+1
    eor  r0, r24
    std  Y+1, r0
    ldi  r16, 0x09
    ldd  r0, Y+57
    eor  r0, r16
    std  Y+57, r0
    ldi  r16, 0x11
    ldd  r0, Y+37
    eor  r0, r16
    std  Y+37, r0
    ldd  r0, Y+45
    eor  r0, r16
    std  Y+45, r0
    ldi  r16, 0x19
    ldd  r0, Y+25
    eor  r0, r16
    std  Y+25, r0
    ldi  r16, 0x29
    ldd  r0, Y+17
    eor  r0, r16
    std  Y+17, r0
    ldi  r16, 0x51
    ldd  r0, Y+29
    eor  r0, r16
    std  Y+29, r0
    ldi  r16, 0x68
    ldd  r0, Y+0
    eor  r0, r16
    std  Y+0, r0
    ldi  r16, 0x80
    ldd  r0, Z+56
    eor  r0, r16
    std  Z+56, r0
    ldi  r16, 0xa1
    ldd  r0, Y+41
    eor  r0, r16
    std  Y+41, r0
    ldi  r16, 0xa8
    ldd  r0, Y+24
    eor  r0, r16
    std  Y+24, r0
    ldi  r16, 0xc8
    ldd  r0, Y+16
    eor  r0, r16
    std  Y+16, r0
    ldi  r16, 0xe8
    ldd  r0, Y+32
    eor  r0, r16
    std  Y+32, r0
    brtc 1f
    sbiw r30, 4
1:
    ldd  r0, Z+38
    eor  r0, r20
    std  Z+38, r0
    ldd  r0, Z+58
    eor  r0, r20
    std  Z+58, r0
    ldi  r16, 0x02
    ldd  r0, Z+50
    eor  r0, r16
    std  Z+50, r0
    ldi  r16, 0x05
    ldd  r0, Z+62
    eor  r0, r16
    std  Z+62, r0
    ret

.Lpatch2_2:
    set
    ldi  r28, lo8(ducoW + 74)
    ldi  r29, hi8(ducoW + 74)
    ldi  r30, lo8(ducoW + 138)
    ldi  r31, hi8(ducoW + 138)
    rjmp .Lpatch4_2_body
.Lpatch3_2:
    clt
    ldi  r28, lo8(ducoW + 73)
    ldi  r29, hi8(ducoW + 73)
    ldi  r30, lo8(ducoW + 137)
    ldi  r31, hi8(ducoW + 137)
    rjmp .Lpatch4_2_body
.Lpatch4_2:
    clt
    ldi  r28, lo8(ducoW + 72)
    ldi  r29, hi8(ducoW + 72)
    ldi  r30, lo8(ducoW + 136)
    ldi  r31, hi8(ducoW + 136)
.Lpatch4_2_body:
    ldi  r16, 0x04
    ldd  r0, Y+0
    eor  r0, r16
    std  Y+0, r0
    ldi  r17, 0x14
    ldd  r0, Y+24
    eor  r0, r17
    std  Y+24, r0
    ldd  r0, Z+57
    eor  r0, r17
    std  Z+57, r0
    ldi  r18, 0x30
    ldd  r0, Y+56
    eor  r0, r18
    std  Y+56, r0
    ldi  r19, 0x40
    ldd  r0, Z+8
    eor  r0, r19
    std  Z+8, r0
    ldi  r20, 0x01
    ldd  r0, Z+9
    eor  r0, r20
    std  Z+9, r0
    ldd  r0, Z+49
    eor  r0, r20
    std  Z+49, r0
    ldi  r21, 0x02
    ldd  r0, Z+21
    eor  r0, r21
    std  Z+21, r0
    ldd  r0, Z+53
    eor  r0, r21
    std  Z+53, r0
    ldd  r0, Z+61
    eor  r0, r21
    std  Z+61, r0
    ldi  r22, 0x03
    ldd  r0, Z+41
    eor  r0, r22
    std  Z+41, r0
    ldi  r23, 0x05
    ldd  r0, Z+33
    eor  r0, r23
    std  Z+33, r0
    ldi  r24, 0x08
    ldd  r0, Y+12
    eor  r0, r24
    std  Y+12, r0
    ldd  r0, Y+44
    eor  r0, r24
    std  Y+44, r0
    ldi  r25, 0x0a
    ldd  r0, Z+45
    eor  r0, r25
    std  Z+45, r0
    ldi  r26, 0x0c
    ldd  r0, Y+32
    eor  r0, r26
    std  Y+32, r0
    ldi  r27, 0x10
    ldd  r0, Z+0
    eor  r0, r27
    std  Z+0, r0
    ldd  r0, Z+24
    eor  r0, r27
    std  Z+24, r0
    ldd  r0, Z+48
    eor  r0, r27
    std  Z+48, r0
    ldi  r16, 0x20
    ldd  r0, Z+4
    eor  r0, r16
    std  Z+4, r0
    ldd  r0, Z+12
    eor  r0, r16
    std  Z+12, r0
    ldd  r0, Z+36
    eor  r0, r16
    std  Z+36, r0
    ldd  r0, Z+40
    eor  r0, r16
    std  Z+40, r0
    ldd  r0, Z+44
    eor  r0, r16
    std  Z+44, r0
    ldd  r0, Z+56
    eor  r0, r16
    std  Z+56, r0
    ldd  r0, Z+60
    eor  r0, r16
    std  Z+60, r0
    ldi  r17, 0x28
    ldd  r0, Y+36
    eor  r0, r17
    std  Y+36, r0
    ldi  r18, 0x38
    ldd  r0, Z+32
    eor  r0, r18
    std  Z+32, r0
    ldi  r19, 0x50
    ldd  r0, Y+48
    eor  r0, r19
    std  Y+48, r0
    ldi  r25, 0x80
    ldd  r0, Z+20
    eor  r0, r25
    std  Z+20, r0
    ldd  r0, Z+28
    eor  r0, r25
    std  Z+28, r0
    ldi  r23, 0xa0
    ldd  r0, Y+60
    eor  r0, r23
    std  Y+60, r0
    ldi  r22, 0xc8
    ldd  r0, Z+16
    eor  r0, r22
    std  Z+16, r0
    subi r28, lo8(-128)
    sbci r29, hi8(-128)
    subi r30, lo8(-80)
    sbci r31, hi8(-80)
    ldd  r0, Y+8
    eor  r0, r27
    std  Y+8, r0
    ldd  r0, Y+20
    eor  r0, r16
    std  Y+20, r0
    ldd  r0, Y+28
    eor  r0, r16
    std  Y+28, r0
    ldd  r0, Z+48
    eor  r0, r16
    std  Z+48, r0
    ldd  r0, Z+53
    eor  r0, r16
    std  Z+53, r0
    ldd  r0, Z+61
    eor  r0, r16
    std  Z+61, r0
    ldd  r0, Y+5
    eor  r0, r17
    std  Y+5, r0
    ldd  r0, Z+49
    eor  r0, r18
    std  Z+49, r0
    ldd  r0, Y+24
    eor  r0, r19
    std  Y+24, r0
    ldd  r0, Y+53
    eor  r0, r25
    std  Y+53, r0
    ldd  r0, Y+61
    eor  r0, r25
    std  Y+61, r0
    ldd  r0, Y+12
    eor  r0, r23
    std  Y+12, r0
    ldd  r0, Y+36
    eor  r0, r23
    std  Y+36, r0
    ldd  r0, Y+44
    eor  r0, r23
    std  Y+44, r0
    ldd  r0, Y+49
    eor  r0, r22
    std  Y+49, r0
    ldd  r0, Y+9
    eor  r0, r20
    std  Y+9, r0
    ldd  r0, Y+21
    eor  r0, r21
    std  Y+21, r0
    ldd  r0, Y+13
    eor  r0, r24
    std  Y+13, r0
    ldd  r0, Y+1
    eor  r0, r26
    std  Y+1, r0
    ldi  r16, 0x11
    ldd  r0, Y+33
    eor  r0, r16
    std  Y+33, r0
    ldi  r16, 0x12
    ldd  r0, Y+57
    eor  r0, r16
    std  Y+57, r0
    ldi  r16, 0x21
    ldd  r0, Z+57
    eor  r0, r16
    std  Z+57, r0
    ldi  r16, 0x22
    ldd  r0, Y+37
    eor  r0, r16
    std  Y+37, r0
    ldd  r0, Y+45
    eor  r0, r16
    std  Y+45, r0
    ldi  r16, 0x33
    ldd  r0, Y+25
    eor  r0, r16
    std  Y+25, r0
    ldi  r16, 0x42
    ldd  r0, Y+41
    eor  r0, r16
    std  Y+41, r0
    ldi  r16, 0x53
    ldd  r0, Y+17
    eor  r0, r16
    std  Y+17, r0
    ldi  r16, 0x90
    ldd  r0, Y+16
    eor  r0, r16
    std  Y+16, r0
    ldi  r16, 0xa2
    ldd  r0, Y+29
    eor  r0, r16
    std  Y+29, r0
    ldi  r16, 0xd0
    ldd  r0, Y+0
    eor  r0, r16
    std  Y+0, r0
    ldd  r0, Y+32
    eor  r0, r16
    std  Y+32, r0
    brtc 1f
    sbiw r30, 4
1:
    ldd  r0, Z+26
    eor  r0, r20
    std  Z+26, r0
    ldd  r0, Z+38
    eor  r0, r21
    std  Z+38, r0
    ldi  r16, 0x03
    ldd  r0, Z+58
    eor  r0, r16
    std  Z+58, r0
    ldi  r16, 0x05
    ldd  r0, Z+50
    eor  r0, r16
    std  Z+50, r0
    ldi  r16, 0x0a
    ldd  r0, Z+62
    eor  r0, r16
    std  Z+62, r0
    ret

.Lpatch2_4:
    set
    ldi  r28, lo8(ducoW + 74)
    ldi  r29, hi8(ducoW + 74)
    ldi  r30, lo8(ducoW + 138)
    ldi  r31, hi8(ducoW + 138)
    rjmp .Lpatch4_4_body
.Lpatch3_4:
    clt
    ldi  r28, lo8(ducoW + 73)
    ldi  r29, hi8(ducoW + 73)
    ldi  r30, lo8(ducoW + 137)
    ldi  r31, hi8(ducoW + 137)
    rjmp .Lpatch4_4_body
.Lpatch4_4:
    clt
    ldi  r28, lo8(ducoW + 72)
    ldi  r29, hi8(ducoW + 72)
    ldi  r30, lo8(ducoW + 136)
    ldi  r31, hi8(ducoW + 136)
.Lpatch4_4_body:
    ldi  r16, 0x08
    ldd  r0, Y+0
    eor  r0, r16
    std  Y+0, r0
    ldi  r17, 0x10
    ldd  r0, Y+12
    eor  r0, r17
    std  Y+12, r0
    ldd  r0, Y+44
    eor  r0, r17
    std  Y+44, r0
    ldi  r18, 0x18
    ldd  r0, Y+32
    eor  r0, r18
    std  Y+32, r0
    ldi  r19, 0x28
    ldd  r0, Y+24
    eor  r0, r19
    std  Y+24, r0
    ldd  r0, Z+57
    eor  r0, r19
    std  Z+57, r0
    ldi  r20, 0x60
    ldd  r0, Y+56
    eor  r0, r20
    std  Y+56, r0
    ldi  r21, 0x80
    ldd  r0, Z+8
    eor  r0, r21
    std  Z+8, r0
    ldi  r22, 0x01
    ldd  r0, Y+61
    eor  r0, r22
    std  Y+61, r0
    ldd  r0, Z+17
    eor  r0, r22
    std  Z+17, r0
    ldd  r0, Z+29
    eor  r0, r22
    std  Z+29, r0
    ldi  r23, 0x02
    ldd  r0, Z+9
    eor  r0, r23
    std  Z+9, r0
    ldd  r0, Z+49
    eor  r0, r23
    std  Z+49, r0
    ldi  r24, 0x04
    ldd  r0, Z+53
    eor  r0, r24
    std  Z+53, r0
    ldd  r0, Z+61
    eor  r0, r24
    std  Z+61, r0
    ldi  r25, 0x05
    ldd  r0, Z+21
    eor  r0, r25
    std  Z+21, r0
    ldi  r26, 0x06
    ldd  r0, Z+41
    eor  r0, r26
    std  Z+41, r0
    ldi  r27, 0x0a
    ldd  r0, Z+33
    eor  r0, r27
    std  Z+33, r0
    ldi  r16, 0x14
    ldd  r0, Z+45
    eor  r0, r16
    std  Z+45, r0
    ldi  r17, 0x20
    ldd  r0, Z+0
    eor  r0, r17
    std  Z+0, r0
    ldd  r0, Z+24
    eor  r0, r17
    std  Z+24, r0
    ldd  r0, Z+48
    eor  r0, r17
    std  Z+48, r0
    ldi  r18, 0x40
    ldd  r0, Y+60
    eor  r0, r18
    std  Y+60, r0
    ldd  r0, Z+4
    eor  r0, r18
    std  Z+4, r0
    ldd  r0, Z+12
    eor  r0, r18
    std  Z+12, r0
    ldd  r0, Z+36
    eor  r0, r18
    std  Z+36, r0
    ldd  r0, Z+40
    eor  r0, r18
    std  Z+40, r0
    ldd  r0, Z+44
    eor  r0, r18
    std  Z+44, r0
    ldd  r0, Z+56
    eor  r0, r18
    std  Z+56, r0
    ldd  r0, Z+60
    eor  r0, r18
    std  Z+60, r0
    ldi  r19, 0x50
    ldd  r0, Y+36
    eor  r0, r19
    std  Y+36, r0
    ldi  r20, 0x70
    ldd  r0, Z+32
    eor  r0, r20
    std  Z+32, r0
    ldi  r21, 0x90
    ldd  r0, Z+16
    eor  r0, r21
    std  Z+16, r0
    ldi  r16, 0xa0
    ldd  r0, Y+48
    eor  r0, r16
    std  Y+48, r0
    subi r28, lo8(-128)
    sbci r29, hi8(-128)
    subi r30, lo8(-80)
    sbci r31, hi8(-80)
    ldd  r0, Y+8
    eor  r0, r17
    std  Y+8, r0
    ldd  r0, Y+16
    eor  r0, r17
    std  Y+16, r0
    ldd  r0, Y+12
    eor  r0, r18
    std  Y+12, r0
    ldd  r0, Y+20
    eor  r0, r18
    std  Y+20, r0
    ldd  r0, Y+28
    eor  r0, r18
    std  Y+28, r0
    ldd  r0, Y+36
    eor  r0, r18
    std  Y+36, r0
    ldd  r0, Y+44
    eor  r0, r18
    std  Y+44, r0
    ldd  r0, Z+48
    eor  r0, r18
    std  Z+48, r0
    ldd  r0, Z+53
    eor  r0, r18
    std  Z+53, r0
    ldd  r0, Z+61
    eor  r0, r18
    std  Z+61, r0
    ldd  r0, Y+5
    eor  r0, r19
    std  Y+5, r0
    ldd  r0, Z+49
    eor  r0, r20
    std  Z+49, r0
    ldd  r0, Y+49
    eor  r0, r21
    std  Y+49, r0
    ldd  r0, Y+0
    eor  r0, r16
    std  Y+0, r0
    ldd  r0, Y+24
    eor  r0, r16
    std  Y+24, r0
    ldd  r0, Y+32
    eor  r0, r16
    std  Y+32, r0
    ldd  r0, Y+9
    eor  r0, r23
    std  Y+9, r0
    ldd  r0, Y+21
    eor  r0, r24
    std  Y+21, r0
    ldi  r16, 0x11
    ldd  r0, Y+13
    eor  r0, r16
    std  Y+13, r0
    ldi  r16, 0x19
    ldd  r0, Y+1
    eor  r0, r16
    std  Y+1, r0
    ldi  r16, 0x23
    ldd  r0, Y+33
    eor  r0, r16
    std  Y+33, r0
    ldi  r16, 0x24
    ldd  r0, Y+57
    eor  r0, r16
    std  Y+57, r0
    ldi  r16, 0x42
    ldd  r0, Z+57
    eor  r0, r16
    std  Z+57, r0
    ldi  r16, 0x44
    ldd  r0, Y+29
    eor  r0, r16
    std  Y+29, r0
    ldi  r16, 0x45
    ldd  r0, Y+37
    eor  r0, r16
    std  Y+37, r0
    ldd  r0, Y+45
    eor  r0, r16
    std  Y+45, r0
    ldi  r16, 0x66
    ldd  r0, Y+25
    eor  r0, r16
    std  Y+25, r0
    ldi  r16, 0x84
    ldd  r0, Y+41
    eor  r0, r16
    std  Y+41, r0
    ldi  r16, 0xa7
    ldd  r0, Y+17
    eor  r0, r16
    std  Y+17, r0
    brtc 1f
    sbiw r30, 4
1:
    ldd  r0, Z+14
    eor  r0, r22
    std  Z+14, r0
    ldd  r0, Z+34
    eor  r0, r22
    std  Z+34, r0
    ldd  r0, Z+46
    eor  r0, r22
    std  Z+46, r0
    ldd  r0, Z+26
    eor  r0, r23
    std  Z+26, r0
    ldd  r0, Z+38
    eor  r0, r25
    std  Z+38, r0
    ldd  r0, Z+58
    eor  r0, r26
    std  Z+58, r0
    ldd  r0, Z+50
    eor  r0, r27
    std  Z+50, r0
    ldi  r16, 0x14
    ldd  r0, Z+62
    eor  r0, r16
    std  Z+62, r0
    ret

.Lpatch2_8:
    set
    ldi  r28, lo8(ducoW + 74)
    ldi  r29, hi8(ducoW + 74)
    ldi  r30, lo8(ducoW + 138)
    ldi  r31, hi8(ducoW + 138)
    rjmp .Lpatch4_8_body
.Lpatch3_8:
    clt
    ldi  r28, lo8(ducoW + 73)
    ldi  r29, hi8(ducoW + 73)
    ldi  r30, lo8(ducoW + 137)
    ldi  r31, hi8(ducoW + 137)
    rjmp .Lpatch4_8_body
.Lpatch4_8:
    clt
    ldi  r28, lo8(ducoW + 72)
    ldi  r29, hi8(ducoW + 72)
    ldi  r30, lo8(ducoW + 136)
    ldi  r31, hi8(ducoW + 136)
.Lpatch4_8_body:
    ldi  r16, 0x10
    ldd  r0, Y+0
    eor  r0, r16
    std  Y+0, r0
    ldi  r17, 0x30
    ldd  r0, Y+32
    eor  r0, r17
    std  Y+32, r0
    ldi  r18, 0x50
    ldd  r0, Y+24
    eor  r0, r18
    std  Y+24, r0
    ldd  r0, Z+57
    eor  r0, r18
    std  Z+57, r0
    ldi  r19, 0xc0
    ldd  r0, Y+56
    eor  r0, r19
    std  Y+56, r0
    ldi  r20, 0x01
    ldd  r0, Y+49
    eor  r0, r20
    std  Y+49, r0
    ldi  r21, 0x02
    ldd  r0, Y+61
    eor  r0, r21
    std  Y+61, r0
    ldd  r0, Z+29
    eor  r0, r21
    std  Z+29, r0
    ldi  r22, 0x03
    ldd  r0, Z+17
    eor  r0, r22
    std  Z+17, r0
    ldi  r23, 0x04
    ldd  r0, Z+49
    eor  r0, r23
    std  Z+49, r0
    ldi  r24, 0x05
    ldd  r0, Z+9
    eor  r0, r24
    std  Z+9, r0
    ldi  r25, 0x08
    ldd  r0, Z+53
    eor  r0, r25
    std  Z+53, r0
    ldd  r0, Z+61
    eor  r0, r25
    std  Z+61, r0
    ldi  r26, 0x0a
    ldd  r0, Z+21
    eor  r0, r26
    std  Z+21, r0
    ldi  r27, 0x0c
    ldd  r0, Z+41
    eor  r0, r27
    std  Z+41, r0
    ldi  r16, 0x14
    ldd  r0, Z+33
    eor  r0, r16
    std  Z+33, r0
    ldi  r17, 0x20
    ldd  r0, Y+12
    eor  r0, r17
    std  Y+12, r0
    ldd  r0, Y+44
    eor  r0, r17
    std  Y+44, r0
    ldd  r0, Z+16
    eor  r0, r17
    std  Z+16, r0
    ldi  r18, 0x28
    ldd  r0, Z+45
    eor  r0, r18
    std  Z+45, r0
    ldi  r19, 0x40
    ldd  r0, Y+48
    eor  r0, r19
    std  Y+48, r0
    ldd  r0, Z+0
    eor  r0, r19
    std  Z+0, r0
    ldd  r0, Z+24
    eor  r0, r19
    std  Z+24, r0
    ldd  r0, Z+48
    eor  r0, r19
    std  Z+48, r0
    ldi  r18, 0x80
    ldd  r0, Y+60
    eor  r0, r18
    std  Y+60, r0
    ldd  r0, Z+4
    eor  r0, r18
    std  Z+4, r0
    ldd  r0, Z+12
    eor  r0, r18
    std  Z+12, r0
    ldd  r0, Z+36
    eor  r0, r18
    std  Z+36, r0
    ldd  r0, Z+40
    eor  r0, r18
    std  Z+40, r0
    ldd  r0, Z+44
    eor  r0, r18
    std  Z+44, r0
    ldd  r0, Z+56
    eor  r0, r18
    std  Z+56, r0
    ldd  r0, Z+60
    eor  r0, r18
    std  Z+60, r0
    ldi  r16, 0xa0
    ldd  r0, Y+36
    eor  r0, r16
    std  Y+36, r0
    ldi  r27, 0xe0
    ldd  r0, Z+32
    eor  r0, r27
    std  Z+32, r0
    subi r28, lo8(-128)
    sbci r29, hi8(-128)
    subi r30, lo8(-80)
    sbci r31, hi8(-80)
    ldd  r0, Y+49
    eor  r0, r17
    std  Y+49, r0
    ldd  r0, Y+0
    eor  r0, r19
    std  Y+0, r0
    ldd  r0, Y+8
    eor  r0, r19
    std  Y+8, r0
    ldd  r0, Y+16
    eor  r0, r19
    std  Y+16, r0
    ldd  r0, Y+24
    eor  r0, r19
    std  Y+24, r0
    ldd  r0, Y+32
    eor  r0, r19
    std  Y+32, r0
    ldd  r0, Y+12
    eor  r0, r18
    std  Y+12, r0
    ldd  r0, Y+20
    eor  r0, r18
    std  Y+20, r0
    ldd  r0, Y+28
    eor  r0, r18
    std  Y+28, r0
    ldd  r0, Y+36
    eor  r0, r18
    std  Y+36, r0
    ldd  r0, Y+44
    eor  r0, r18
    std  Y+44, r0
    ldd  r0, Z+48
    eor  r0, r18
    std  Z+48, r0
    ldd  r0, Z+53
    eor  r0, r18
    std  Z+53, r0
    ldd  r0, Z+61
    eor  r0, r18
    std  Z+61, r0
    ldd  r0, Y+5
    eor  r0, r16
    std  Y+5, r0
    ldd  r0, Z+49
    eor  r0, r27
    std  Z+49, r0
    ldd  r0, Y+9
    eor  r0, r23
    std  Y+9, r0
    ldd  r0, Y+21
    eor  r0, r25
    std  Y+21, r0
    ldd  r0, Y+41
    eor  r0, r25
    std  Y+41, r0
    ldi  r16, 0x22
    ldd  r0, Y+13
    eor  r0, r16
    std  Y+13, r0
    ldi  r16, 0x33
    ldd  r0, Y+1
    eor  r0, r16
    std  Y+1, r0
    ldi  r16, 0x47
    ldd  r0, Y+33
    eor  r0, r16
    std  Y+33, r0
    ldi  r16, 0x48
    ldd  r0, Y+57
    eor  r0, r16
    std  Y+57, r0
    ldi  r16, 0x4e
    ldd  r0, Y+17
    eor  r0, r16
    std  Y+17, r0
    ldi  r16, 0x84
    ldd  r0, Z+57
    eor  r0, r16
    std  Z+57, r0
    ldi  r16, 0x88
    ldd  r0, Y+29
    eor  r0, r16
    std  Y+29, r0
    ldi  r16, 0x8a
    ldd  r0, Y+37
    eor  r0, r16
    std  Y+37, r0
    ldd  r0, Y+45
    eor  r0, r16
    std  Y+45, r0
    ldi  r16, 0xcd
    ldd  r0, Y+25
    eor  r0, r16
    std  Y+25, r0
    brtc 1f
    sbiw r30, 4
1:
    ldd  r0, Z+2
    eor  r0, r20
    std  Z+2, r0
    ldd  r0, Z+14
    eor  r0, r21
    std  Z+14, r0
    ldd  r0, Z+46
    eor  r0, r21
    std  Z+46, r0
    ldd  r0, Z+34
    eor  r0, r22
    std  Z+34, r0
    ldd  r0, Z+26
    eor  r0, r24
    std  Z+26, r0
    ldd  r0, Z+38
    eor  r0, r26
    std  Z+38, r0
    ldi  r16, 0x0c
    ldd  r0, Z+58
    eor  r0, r16
    std  Z+58, r0
    ldi  r16, 0x14
    ldd  r0, Z+50
    eor  r0, r16
    std  Z+50, r0
    ldi  r16, 0x28
    ldd  r0, Z+62
    eor  r0, r16
    std  Z+62, r0
    ret

.Lpatch2_3:
    set
    ldi  r28, lo8(ducoW + 74)
    ldi  r29, hi8(ducoW + 74)
    ldi  r30, lo8(ducoW + 138)
    ldi  r31, hi8(ducoW + 138)
    rjmp .Lpatch4_3_body
.Lpatch3_3:
    clt
    ldi  r28, lo8(ducoW + 73)
    ldi  r29, hi8(ducoW + 73)
    ldi  r30, lo8(ducoW + 137)
    ldi  r31, hi8(ducoW + 137)
    rjmp .Lpatch4_3_body
.Lpatch4_3:
    clt
    ldi  r28, lo8(ducoW + 72)
    ldi  r29, hi8(ducoW + 72)
    ldi  r30, lo8(ducoW + 136)
    ldi  r31, hi8(ducoW + 136)
.Lpatch4_3_body:
    ldi  r16, 0x06
    ldd  r0, Y+0
    eor  r0, r16
    std  Y+0, r0
    ldi  r17, 0x18
    ldd  r0, Z+0
    eor  r0, r17
    std  Z+0, r0
    ldd  r0, Z+24
    eor  r0, r17
    std  Z+24, r0
    ldi  r18, 0x1e
    ldd  r0, Y+24
    eor  r0, r18
    std  Y+24, r0
    ldd  r0, Z+57
    eor  r0, r18
    std  Z+57, r0
    ldi  r19, 0x28
    ldd  r0, Y+56
    eor  r0, r19
    std  Y+56, r0
    ldi  r20, 0x78
    ldd  r0, Y+48
    eor  r0, r20
    std  Y+48, r0
    ldi  r21, 0xb0
    ldd  r0, Z+40
    eor  r0, r21
    std  Z+40, r0
    ldi  r22, 0xe0
    ldd  r0, Z+8
    eor  r0, r22
    std  Z+8, r0
    ldi  r23, 0x01
    ldd  r0, Z+9
    eor  r0, r23
    std  Z+9, r0
    ldd  r0, Z+49
    eor  r0, r23
    std  Z+49, r0
    ldi  r24, 0x02
    ldd  r0, Z+41
    eor  r0, r24
    std  Z+41, r0
    ldi  r25, 0x03
    ldd  r0, Z+21
    eor  r0, r25
    std  Z+21, r0
    ldd  r0, Z+53
    eor  r0, r25
    std  Z+53, r0
    ldd  r0, Z+61
    eor  r0, r25
    std  Z+61, r0
    ldi  r26, 0x07
    ldd  r0, Z+33
    eor  r0, r26
    std  Z+33, r0
    ldi  r27, 0x0a
    ldd  r0, Y+32
    eor  r0, r27
    std  Y+32, r0
    ldi  r16, 0x0c
    ldd  r0, Y+12
    eor  r0, r16
    std  Y+12, r0
    ldd  r0, Y+44
    eor  r0, r16
    std  Y+44, r0
    ldi  r17, 0x0f
    ldd  r0, Z+45
    eor  r0, r17
    std  Z+45, r0
    ldi  r18, 0x30
    ldd  r0, Z+4
    eor  r0, r18
    std  Z+4, r0
    ldd  r0, Z+12
    eor  r0, r18
    std  Z+12, r0
    ldd  r0, Z+36
    eor  r0, r18
    std  Z+36, r0
    ldd  r0, Z+44
    eor  r0, r18
    std  Z+44, r0
    ldd  r0, Z+56
    eor  r0, r18
    std  Z+56, r0
    ldd  r0, Z+60
    eor  r0, r18
    std  Z+60, r0
    ldi  r19, 0x3c
    ldd  r0, Y+36
    eor  r0, r19
    std  Y+36, r0
    ldi  r20, 0x98
    ldd  r0, Z+48
    eor  r0, r20
    std  Z+48, r0
    ldi  r21, 0xa4
    ldd  r0, Z+32
    eor  r0, r21
    std  Z+32, r0
    ldi  r22, 0xac
    ldd  r0, Z+16
    eor  r0, r22
    std  Z+16, r0
    ldi  r17, 0xc0
    ldd  r0, Z+20
    eor  r0, r17
    std  Z+20, r0
    ldd  r0, Z+28
    eor  r0, r17
    std  Z+28, r0
    ldi  r26, 0xf0
    ldd  r0, Y+60
    eor  r0, r26
    std  Y+60, r0
    subi r28, lo8(-128)
    sbci r29, hi8(-128)
    subi r30, lo8(-80)
    sbci r31, hi8(-80)
    ldd  r0, Y+13
    eor  r0, r16
    std  Y+13, r0
    ldd  r0, Y+20
    eor  r0, r18
    std  Y+20, r0
    ldd  r0, Y+28
    eor  r0, r18
    std  Y+28, r0
    ldd  r0, Z+48
    eor  r0, r18
    std  Z+48, r0
    ldd  r0, Z+53
    eor  r0, r18
    std  Z+53, r0
    ldd  r0, Z+61
    eor  r0, r18
    std  Z+61, r0
    ldd  r0, Y+5
    eor  r0, r19
    std  Y+5, r0
    ldd  r0, Y+8
    eor  r0, r20
    std  Y+8, r0
    ldd  r0, Z+49
    eor  r0, r21
    std  Z+49, r0
    ldd  r0, Y+49
    eor  r0, r22
    std  Y+49, r0
    ldd  r0, Y+53
    eor  r0, r17
    std  Y+53, r0
    ldd  r0, Y+61
    eor  r0, r17
    std  Y+61, r0
    ldd  r0, Y+12
    eor  r0, r26
    std  Y+12, r0
    ldd  r0, Y+36
    eor  r0, r26
    std  Y+36, r0
    ldd  r0, Y+44
    eor  r0, r26
    std  Y+44, r0
    ldd  r0, Y+9
    eor  r0, r23
    std  Y+9, r0
    ldd  r0, Y+21
    eor  r0, r25
    std  Y+21, r0
    ldd  r0, Y+1
    eor  r0, r27
    std  Y+1, r0
    ldi  r16, 0x19
    ldd  r0, Y+33
    eor  r0, r16
    std  Y+33, r0
    ldi  r16, 0x1b
    ldd  r0, Y+57
    eor  r0, r16
    std  Y+57, r0
    ldi  r16, 0x2a
    ldd  r0, Y+25
    eor  r0, r16
    std  Y+25, r0
    ldi  r16, 0x33
    ldd  r0, Y+37
    eor  r0, r16
    std  Y+37, r0
    ldd  r0, Y+45
    eor  r0, r16
    std  Y+45, r0
    ldi  r16, 0x38
    ldd  r0, Y+32
    eor  r0, r16
    std  Y+32, r0
    ldi  r16, 0x58
    ldd  r0, Y+16
    eor  r0, r16
    std  Y+16, r0
    ldi  r16, 0x7a
    ldd  r0, Y+17
    eor  r0, r16
    std  Y+17, r0
    ldi  r16, 0x80
    ldd  r0, Z+56
    eor  r0, r16
    std  Z+56, r0
    ldi  r16, 0xb1
    ldd  r0, Z+57
    eor  r0, r16
    std  Z+57, r0
    ldi  r16, 0xb8
    ldd  r0, Y+0
    eor  r0, r16
    std  Y+0, r0
    ldi  r16, 0xe3
    ldd  r0, Y+41
    eor  r0, r16
    std  Y+41, r0
    ldi  r16, 0xf3
    ldd  r0, Y+29
    eor  r0, r16
    std  Y+29, r0
    ldi  r16, 0xf8
    ldd  r0, Y+24
    eor  r0, r16
    std  Y+24, r0
    brtc 1f
    sbiw r30, 4
1:
    ldd  r0, Z+26
    eor  r0, r23
    std  Z+26, r0
    ldd  r0, Z+58
    eor  r0, r24
    std  Z+58, r0
    ldd  r0, Z+38
    eor  r0, r25
    std  Z+38, r0
    ldi  r16, 0x07
    ldd  r0, Z+50
    eor  r0, r16
    std  Z+50, r0
    ldi  r16, 0x0f
    ldd  r0, Z+62
    eor  r0, r16
    std  Z+62, r0
    ret

.Lpatch2_7:
    set
    ldi  r28, lo8(ducoW + 74)
    ldi  r29, hi8(ducoW + 74)
    ldi  r30, lo8(ducoW + 138)
    ldi  r31, hi8(ducoW + 138)
    rjmp .Lpatch4_7_body
.Lpatch3_7:
    clt
    ldi  r28, lo8(ducoW + 73)
    ldi  r29, hi8(ducoW + 73)
    ldi  r30, lo8(ducoW + 137)
    ldi  r31, hi8(ducoW + 137)
    rjmp .Lpatch4_7_body
.Lpatch4_7:
    clt
    ldi  r28, lo8(ducoW + 72)
    ldi  r29, hi8(ducoW + 72)
    ldi  r30, lo8(ducoW + 136)
    ldi  r31, hi8(ducoW + 136)
.Lpatch4_7_body:
    ldi  r16, 0x0e
    ldd  r0, Y+0
    eor  r0, r16
    std  Y+0, r0
    ldi  r17, 0x12
    ldd  r0, Y+32
    eor  r0, r17
    std  Y+32, r0
    ldi  r18, 0x1c
    ldd  r0, Y+12
    eor  r0, r18
    std  Y+12, r0
    ldd  r0, Y+44
    eor  r0, r18
    std  Y+44, r0
    ldi  r19, 0x36
    ldd  r0, Y+24
    eor  r0, r19
    std  Y+24, r0
    ldd  r0, Z+57
    eor  r0, r19
    std  Z+57, r0
    ldi  r20, 0x38
    ldd  r0, Z+0
    eor  r0, r20
    std  Z+0, r0
    ldd  r0, Z+24
    eor  r0, r20
    std  Z+24, r0
    ldi  r21, 0x48
    ldd  r0, Y+56
    eor  r0, r21
    std  Y+56, r0
    ldi  r22, 0x60
    ldd  r0, Z+8
    eor  r0, r22
    std  Z+8, r0
    ldi  r23, 0xd8
    ldd  r0, Y+48
    eor  r0, r23
    std  Y+48, r0
    ldi  r24, 0xf0
    ldd  r0, Z+40
    eor  r0, r24
    std  Z+40, r0
    ldi  r25, 0x01
    ldd  r0, Y+61
    eor  r0, r25
    std  Y+61, r0
    ldd  r0, Z+17
    eor  r0, r25
    std  Z+17, r0
    ldd  r0, Z+29
    eor  r0, r25
    std  Z+29, r0
    ldi  r26, 0x03
    ldd  r0, Z+9
    eor  r0, r26
    std  Z+9, r0
    ldd  r0, Z+49
    eor  r0, r26
    std  Z+49, r0
    ldi  r27, 0x04
    ldd  r0, Z+41
    eor  r0, r27
    std  Z+41, r0
    ldi  r16, 0x06
    ldd  r0, Z+21
    eor  r0, r16
    std  Z+21, r0
    ldi  r17, 0x07
    ldd  r0, Z+53
    eor  r0, r17
    std  Z+53, r0
    ldd  r0, Z+61
    eor  r0, r17
    std  Z+61, r0
    ldi  r18, 0x0d
    ldd  r0, Z+33
    eor  r0, r18
    std  Z+33, r0
    ldi  r19, 0x1b
    ldd  r0, Z+45
    eor  r0, r19
    std  Z+45, r0
    ldi  r20, 0x3c
    ldd  r0, Z+16
    eor  r0, r20
    std  Z+16, r0
    ldi  r21, 0x6c
    ldd  r0, Y+36
    eor  r0, r21
    std  Y+36, r0
    ldi  r22, 0x70
    ldd  r0, Z+4
    eor  r0, r22
    std  Z+4, r0
    ldd  r0, Z+12
    eor  r0, r22
    std  Z+12, r0
    ldd  r0, Z+36
    eor  r0, r22
    std  Z+36, r0
    ldd  r0, Z+44
    eor  r0, r22
    std  Z+44, r0
    ldd  r0, Z+56
    eor  r0, r22
    std  Z+56, r0
    ldd  r0, Z+60
    eor  r0, r22
    std  Z+60, r0
    ldi  r23, 0xb0
    ldd  r0, Y+60
    eor  r0, r23
    std  Y+60, r0
    ldi  r24, 0xb8
    ldd  r0, Z+48
    eor  r0, r24
    std  Z+48, r0
    ldi  r19, 0xc0
    ldd  r0, Z+20
    eor  r0, r19
    std  Z+20, r0
    ldd  r0, Z+28
    eor  r0, r19
    std  Z+28, r0
    ldi  r18, 0xd4
    ldd  r0, Z+32
    eor  r0, r18
    std  Z+32, r0
    subi r28, lo8(-128)
    sbci r29, hi8(-128)
    subi r30, lo8(-80)
    sbci r31, hi8(-80)
    ldd  r0, Y+21
    eor  r0, r17
    std  Y+21, r0
    ldd  r0, Y+49
    eor  r0, r20
    std  Y+49, r0
    ldd  r0, Y+5
    eor  r0, r21
    std  Y+5, r0
    ldd  r0, Y+20
    eor  r0, r22
    std  Y+20, r0
    ldd  r0, Y+28
    eor  r0, r22
    std  Y+28, r0
    ldd  r0, Z+48
    eor  r0, r22
    std  Z+48, r0
    ldd  r0, Z+53
    eor  r0, r22
    std  Z+53, r0
    ldd  r0, Z+61
    eor  r0, r22
    std  Z+61, r0
    ldd  r0, Y+12
    eor  r0, r23
    std  Y+12, r0
    ldd  r0, Y+36
    eor  r0, r23
    std  Y+36, r0
    ldd  r0, Y+44
    eor  r0, r23
    std  Y+44, r0
    ldd  r0, Y+8
    eor  r0, r24
    std  Y+8, r0
    ldd  r0, Y+53
    eor  r0, r19
    std  Y+53, r0
    ldd  r0, Y+61
    eor  r0, r19
    std  Y+61, r0
    ldd  r0, Z+49
    eor  r0, r18
    std  Z+49, r0
    ldd  r0, Y+9
    eor  r0, r26
    std  Y+9, r0
    ldi  r17, 0x13
    ldd  r0, Y+1
    eor  r0, r17
    std  Y+1, r0
    ldi  r17, 0x18
    ldd  r0, Y+0
    eor  r0, r17
    std  Y+0, r0
    ldi  r17, 0x1d
    ldd  r0, Y+13
    eor  r0, r17
    std  Y+13, r0
    ldi  r17, 0x3a
    ldd  r0, Y+33
    eor  r0, r17
    std  Y+33, r0
    ldi  r17, 0x3f
    ldd  r0, Y+57
    eor  r0, r17
    std  Y+57, r0
    ldi  r17, 0x4c
    ldd  r0, Y+25
    eor  r0, r17
    std  Y+25, r0
    ldi  r17, 0x58
    ldd  r0, Y+24
    eor  r0, r17
    std  Y+24, r0
    ldi  r17, 0x67
    ldd  r0, Y+41
    eor  r0, r17
    std  Y+41, r0
    ldi  r17, 0x76
    ldd  r0, Y+37
    eor  r0, r17
    std  Y+37, r0
    ldd  r0, Y+45
    eor  r0, r17
    std  Y+45, r0
    ldi  r17, 0x78
    ldd  r0, Y+16
    eor  r0, r17
    std  Y+16, r0
    ldi  r17, 0x80
    ldd  r0, Z+56
    eor  r0, r17
    std  Z+56, r0
    ldi  r17, 0x98
    ldd  r0, Y+32
    eor  r0, r17
    std  Y+32, r0
    ldi  r17, 0xb7
    ldd  r0, Y+29
    eor  r0, r17
    std  Y+29, r0
    ldi  r17, 0xdd
    ldd  r0, Y+17
    eor  r0, r17
    std  Y+17, r0
    ldi  r17, 0xf3
    ldd  r0, Z+57
    eor  r0, r17
    std  Z+57, r0
    brtc 1f
    sbiw r30, 4
1:
    ldd  r0, Z+14
    eor  r0, r25
    std  Z+14, r0
    ldd  r0, Z+34
    eor  r0, r25
    std  Z+34, r0
    ldd  r0, Z+46
    eor  r0, r25
    std  Z+46, r0
    ldd  r0, Z+26
    eor  r0, r26
    std  Z+26, r0
    ldd  r0, Z+58
    eor  r0, r27
    std  Z+58, r0
    ldd  r0, Z+38
    eor  r0, r16
    std  Z+38, r0
    ldi  r16, 0x0d
    ldd  r0, Z+50
    eor  r0, r16
    std  Z+50, r0
    ldi  r16, 0x1b
    ldd  r0, Z+62
    eor  r0, r16
    std  Z+62, r0
    ret

.Lpatch2_15:
    set
    ldi  r28, lo8(ducoW + 74)
    ldi  r29, hi8(ducoW + 74)
    ldi  r30, lo8(ducoW + 138)
    ldi  r31, hi8(ducoW + 138)
    rjmp .Lpatch4_15_body
.Lpatch3_15:
    clt
    ldi  r28, lo8(ducoW + 73)
    ldi  r29, hi8(ducoW + 73)
    ldi  r30, lo8(ducoW + 137)
    ldi  r31, hi8(ducoW + 137)
    rjmp .Lpatch4_15_body
.Lpatch4_15:
    clt
    ldi  r28, lo8(ducoW + 72)
    ldi  r29, hi8(ducoW + 72)
    ldi  r30, lo8(ducoW + 136)
    ldi  r31, hi8(ducoW + 136)
.Lpatch4_15_body:
    ldi  r16, 0x1e
    ldd  r0, Y+0
    eor  r0, r16
    std  Y+0, r0
    ldi  r17, 0x22
    ldd  r0, Y+32
    eor  r0, r17
    std  Y+32, r0
    ldi  r18, 0x3c
    ldd  r0, Y+12
    eor  r0, r18
    std  Y+12, r0
    ldd  r0, Y+44
    eor  r0, r18
    std  Y+44, r0
    ldi  r19, 0x60
    ldd  r0, Z+8
    eor  r0, r19
    std  Z+8, r0
    ldi  r20, 0x66
    ldd  r0, Y+24
    eor  r0, r20
    std  Y+24, r0
    ldd  r0, Z+57
    eor  r0, r20
    std  Z+57, r0
    ldi  r21, 0x70
    ldd  r0, Z+40
    eor  r0, r21
    std  Z+40, r0
    ldi  r22, 0x78
    ldd  r0, Z+0
    eor  r0, r22
    std  Z+0, r0
    ldd  r0, Z+24
    eor  r0, r22
    std  Z+24, r0
    ldi  r23, 0x88
    ldd  r0, Y+56
    eor  r0, r23
    std  Y+56, r0
    ldi  r24, 0x98
    ldd  r0, Y+48
    eor  r0, r24
    std  Y+48, r0
    ldi  r25, 0x01
    ldd  r0, Y+49
    eor  r0, r25
    std  Y+49, r0
    ldi  r26, 0x02
    ldd  r0, Z+17
    eor  r0, r26
    std  Z+17, r0
    ldi  r27, 0x03
    ldd  r0, Y+61
    eor  r0, r27
    std  Y+61, r0
    ldd  r0, Z+29
    eor  r0, r27
    std  Z+29, r0
    ldi  r16, 0x06
    ldd  r0, Z+9
    eor  r0, r16
    std  Z+9, r0
    ldi  r17, 0x07
    ldd  r0, Z+49
    eor  r0, r17
    std  Z+49, r0
    ldi  r18, 0x08
    ldd  r0, Z+41
    eor  r0, r18
    std  Z+41, r0
    ldi  r19, 0x0c
    ldd  r0, Z+21
    eor  r0, r19
    std  Z+21, r0
    ldi  r20, 0x0f
    ldd  r0, Z+53
    eor  r0, r20
    std  Z+53, r0
    ldd  r0, Z+61
    eor  r0, r20
    std  Z+61, r0
    ldi  r21, 0x19
    ldd  r0, Z+33
    eor  r0, r21
    std  Z+33, r0
    ldi  r22, 0x1c
    ldd  r0, Z+16
    eor  r0, r22
    std  Z+16, r0
    ldi  r23, 0x30
    ldd  r0, Y+60
    eor  r0, r23
    std  Y+60, r0
    ldi  r24, 0x33
    ldd  r0, Z+45
    eor  r0, r24
    std  Z+45, r0
    ldi  r24, 0x34
    ldd  r0, Z+32
    eor  r0, r24
    std  Z+32, r0
    ldi  r21, 0xc0
    ldd  r0, Z+20
    eor  r0, r21
    std  Z+20, r0
    ldd  r0, Z+28
    eor  r0, r21
    std  Z+28, r0
    ldi  r19, 0xcc
    ldd  r0, Y+36
    eor  r0, r19
    std  Y+36, r0
    ldi  r18, 0xf0
    ldd  r0, Z+4
    eor  r0, r18
    std  Z+4, r0
    ldd  r0, Z+12
    eor  r0, r18
    std  Z+12, r0
    ldd  r0, Z+36
    eor  r0, r18
    std  Z+36, r0
    ldd  r0, Z+44
    eor  r0, r18
    std  Z+44, r0
    ldd  r0, Z+56
    eor  r0, r18
    std  Z+56, r0
    ldd  r0, Z+60
    eor  r0, r18
    std  Z+60, r0
    ldi  r16, 0xf8
    ldd  r0, Z+48
    eor  r0, r16
    std  Z+48, r0
    subi r28, lo8(-128)
    sbci r29, hi8(-128)
    subi r30, lo8(-80)
    sbci r31, hi8(-80)
    ldd  r0, Y+21
    eor  r0, r20
    std  Y+21, r0
    ldd  r0, Y+49
    eor  r0, r22
    std  Y+49, r0
    ldd  r0, Y+12
    eor  r0, r23
    std  Y+12, r0
    ldd  r0, Y+36
    eor  r0, r23
    std  Y+36, r0
    ldd  r0, Y+44
    eor  r0, r23
    std  Y+44, r0
    ldd  r0, Z+49
    eor  r0, r24
    std  Z+49, r0
    ldd  r0, Y+53
    eor  r0, r21
    std  Y+53, r0
    ldd  r0, Y+61
    eor  r0, r21
    std  Y+61, r0
    ldd  r0, Y+5
    eor  r0, r19
    std  Y+5, r0
    ldd  r0, Y+20
    eor  r0, r18
    std  Y+20, r0
    ldd  r0, Y+28
    eor  r0, r18
    std  Y+28, r0
    ldd  r0, Z+48
    eor  r0, r18
    std  Z+48, r0
    ldd  r0, Z+53
    eor  r0, r18
    std  Z+53, r0
    ldd  r0, Z+61
    eor  r0, r18
    std  Z+61, r0
    ldd  r0, Y+8
    eor  r0, r16
    std  Y+8, r0
    ldd  r0, Y+9
    eor  r0, r17
    std  Y+9, r0
    ldi  r16, 0x18
    ldd  r0, Y+24
    eor  r0, r16
    std  Y+24, r0
    ldi  r16, 0x20
    ldd  r0, Y+1
    eor  r0, r16
    std  Y+1, r0
    ldi  r16, 0x38
    ldd  r0, Y+16
    eor  r0, r16
    std  Y+16, r0
    ldi  r16, 0x3f
    ldd  r0, Y+13
    eor  r0, r16
    std  Y+13, r0
    ldd  r0, Y+29
    eor  r0, r16
    std  Y+29, r0
    ldi  r16, 0x58
    ldd  r0, Y+0
    eor  r0, r16
    std  Y+0, r0
    ldi  r16, 0x6f
    ldd  r0, Y+41
    eor  r0, r16
    std  Y+41, r0
    ldi  r16, 0x77
    ldd  r0, Y+57
    eor  r0, r16
    std  Y+57, r0
    ldd  r0, Z+57
    eor  r0, r16
    std  Z+57, r0
    ldi  r16, 0x7d
    ldd  r0, Y+33
    eor  r0, r16
    std  Y+33, r0
    ldi  r16, 0x80
    ldd  r0, Z+56
    eor  r0, r16
    std  Z+56, r0
    ldi  r16, 0x81
    ldd  r0, Y+25
    eor  r0, r16
    std  Y+25, r0
    ldi  r16, 0x93
    ldd  r0, Y+17
    eor  r0, r16
    std  Y+17, r0
    ldi  r16, 0xd8
    ldd  r0, Y+32
    eor  r0, r16
    std  Y+32, r0
    ldi  r16, 0xfc
    ldd  r0, Y+37
    eor  r0, r16
    std  Y+37, r0
    ldd  r0, Y+45
    eor  r0, r16
    std  Y+45, r0
    brtc 1f
    sbiw r30, 4
1:
    ldd  r0, Z+2
    eor  r0, r25
    std  Z+2, r0
    ldd  r0, Z+34
    eor  r0, r26
    std  Z+34, r0
    ldd  r0, Z+14
    eor  r0, r27
    std  Z+14, r0
    ldd  r0, Z+46
    eor  r0, r27
    std  Z+46, r0
    ldi  r16, 0x06
    ldd  r0, Z+26
    eor  r0, r16
    std  Z+26, r0
    ldi  r16, 0x08
    ldd  r0, Z+58
    eor  r0, r16
    std  Z+58, r0
    ldi  r16, 0x0c
    ldd  r0, Z+38
    eor  r0, r16
    std  Z+38, r0
    ldi  r16, 0x19
    ldd  r0, Z+50
    eor  r0, r16
    std  Z+50, r0
    ldi  r16, 0x33
    ldd  r0, Z+62
    eor  r0, r16
    std  Z+62, r0
    ret

.Lpatch2_9:
    set
    ldi  r28, lo8(ducoW + 74)
    ldi  r29, hi8(ducoW + 74)
    ldi  r30, lo8(ducoW + 138)
    ldi  r31, hi8(ducoW + 138)
    rjmp .Lpatch4_9_body
.Lpatch3_9:
    clt
    ldi  r28, lo8(ducoW + 73)
    ldi  r29, hi8(ducoW + 73)
    ldi  r30, lo8(ducoW + 137)
    ldi  r31, hi8(ducoW + 137)
    rjmp .Lpatch4_9_body
.Lpatch4_9:
    clt
    ldi  r28, lo8(ducoW + 72)
    ldi  r29, hi8(ducoW + 72)
    ldi  r30, lo8(ducoW + 136)
    ldi  r31, hi8(ducoW + 136)
.Lpatch4_9_body:
    ldi  r16, 0x10
    ldd  r0, Z+40
    eor  r0, r16
    std  Z+40, r0
    ldi  r17, 0x12
    ldd  r0, Y+0
    eor  r0, r17
    std  Y+0, r0
    ldi  r18, 0x24
    ldd  r0, Y+12
    eor  r0, r18
    std  Y+12, r0
    ldd  r0, Y+44
    eor  r0, r18
    std  Y+44, r0
    ldi  r19, 0x36
    ldd  r0, Y+32
    eor  r0, r19
    std  Y+32, r0
    ldi  r20, 0x48
    ldd  r0, Z+0
    eor  r0, r20
    std  Z+0, r0
    ldd  r0, Z+24
    eor  r0, r20
    std  Z+24, r0
    ldi  r21, 0x5a
    ldd  r0, Y+24
    eor  r0, r21
    std  Y+24, r0
    ldd  r0, Z+57
    eor  r0, r21
    std  Z+57, r0
    ldi  r22, 0x68
    ldd  r0, Y+48
    eor  r0, r22
    std  Y+48, r0
    ldi  r23, 0xa0
    ldd  r0, Z+8
    eor  r0, r23
    std  Z+8, r0
    ldi  r24, 0xd8
    ldd  r0, Y+56
    eor  r0, r24
    std  Y+56, r0
    ldi  r25, 0x01
    ldd  r0, Y+49
    eor  r0, r25
    std  Y+49, r0
    ldi  r26, 0x02
    ldd  r0, Y+61
    eor  r0, r26
    std  Y+61, r0
    ldd  r0, Z+29
    eor  r0, r26
    std  Z+29, r0
    ldi  r27, 0x03
    ldd  r0, Z+17
    eor  r0, r27
    std  Z+17, r0
    ldi  r16, 0x04
    ldd  r0, Z+49
    eor  r0, r16
    std  Z+49, r0
    ldi  r17, 0x05
    ldd  r0, Z+9
    eor  r0, r17
    std  Z+9, r0
    ldi  r18, 0x09
    ldd  r0, Z+53
    eor  r0, r18
    std  Z+53, r0
    ldd  r0, Z+61
    eor  r0, r18
    std  Z+61, r0
    ldi  r19, 0x0b
    ldd  r0, Z+21
    eor  r0, r19
    std  Z+21, r0
    ldi  r20, 0x0d
    ldd  r0, Z+41
    eor  r0, r20
    std  Z+41, r0
    ldi  r21, 0x16
    ldd  r0, Z+33
    eor  r0, r21
    std  Z+33, r0
    ldi  r22, 0x2d
    ldd  r0, Z+45
    eor  r0, r22
    std  Z+45, r0
    ldi  r23, 0x40
    ldd  r0, Z+20
    eor  r0, r23
    std  Z+20, r0
    ldd  r0, Z+28
    eor  r0, r23
    std  Z+28, r0
    ldi  r24, 0x44
    ldd  r0, Z+16
    eor  r0, r24
    std  Z+16, r0
    ldi  r22, 0x7c
    ldd  r0, Z+32
    eor  r0, r22
    std  Z+32, r0
    ldi  r21, 0x90
    ldd  r0, Z+4
    eor  r0, r21
    std  Z+4, r0
    ldd  r0, Z+12
    eor  r0, r21
    std  Z+12, r0
    ldd  r0, Z+36
    eor  r0, r21
    std  Z+36, r0
    ldd  r0, Z+44
    eor  r0, r21
    std  Z+44, r0
    ldd  r0, Z+56
    eor  r0, r21
    std  Z+56, r0
    ldd  r0, Z+60
    eor  r0, r21
    std  Z+60, r0
    ldi  r20, 0xb4
    ldd  r0, Y+36
    eor  r0, r20
    std  Y+36, r0
    ldi  r19, 0xc8
    ldd  r0, Z+48
    eor  r0, r19
    std  Z+48, r0
    ldi  r17, 0xd0
    ldd  r0, Y+60
    eor  r0, r17
    std  Y+60, r0
    subi r28, lo8(-128)
    sbci r29, hi8(-128)
    subi r30, lo8(-80)
    sbci r31, hi8(-80)
    ldd  r0, Y+53
    eor  r0, r23
    std  Y+53, r0
    ldd  r0, Y+61
    eor  r0, r23
    std  Y+61, r0
    ldd  r0, Y+49
    eor  r0, r24
    std  Y+49, r0
    ldd  r0, Z+49
    eor  r0, r22
    std  Z+49, r0
    ldd  r0, Y+20
    eor  r0, r21
    std  Y+20, r0
    ldd  r0, Y+28
    eor  r0, r21
    std  Y+28, r0
    ldd  r0, Z+48
    eor  r0, r21
    std  Z+48, r0
    ldd  r0, Z+53
    eor  r0, r21
    std  Z+53, r0
    ldd  r0, Z+61
    eor  r0, r21
    std  Z+61, r0
    ldd  r0, Y+5
    eor  r0, r20
    std  Y+5, r0
    ldd  r0, Y+8
    eor  r0, r19
    std  Y+8, r0
    ldd  r0, Y+12
    eor  r0, r17
    std  Y+12, r0
    ldd  r0, Y+36
    eor  r0, r17
    std  Y+36, r0
    ldd  r0, Y+44
    eor  r0, r17
    std  Y+44, r0
    ldd  r0, Y+9
    eor  r0, r16
    std  Y+9, r0
    ldd  r0, Y+21
    eor  r0, r18
    std  Y+21, r0
    ldi  r16, 0x14
    ldd  r0, Z+57
    eor  r0, r16
    std  Z+57, r0
    ldi  r16, 0x26
    ldd  r0, Y+13
    eor  r0, r16
    std  Y+13, r0
    ldi  r16, 0x28
    ldd  r0, Y+0
    eor  r0, r16
    std  Y+0, r0
    ldi  r16, 0x35
    ldd  r0, Y+1
    eor  r0, r16
    std  Y+1, r0
    ldi  r16, 0x41
    ldd  r0, Y+57
    eor  r0, r16
    std  Y+57, r0
    ldi  r16, 0x4f
    ldd  r0, Y+33
    eor  r0, r16
    std  Y+33, r0
    ldi  r16, 0x67
    ldd  r0, Y+17
    eor  r0, r16
    std  Y+17, r0
    ldi  r16, 0x80
    ldd  r0, Z+56
    eor  r0, r16
    std  Z+56, r0
    ldi  r16, 0x88
    ldd  r0, Y+16
    eor  r0, r16
    std  Y+16, r0
    ldi  r16, 0x9b
    ldd  r0, Y+37
    eor  r0, r16
    std  Y+37, r0
    ldd  r0, Y+45
    eor  r0, r16
    std  Y+45, r0
    ldi  r16, 0xa8
    ldd  r0, Y+32
    eor  r0, r16
    std  Y+32, r0
    ldi  r16, 0xa9
    ldd  r0, Y+41
    eor  r0, r16
    std  Y+41, r0
    ldi  r16, 0xd4
    ldd  r0, Y+25
    eor  r0, r16
    std  Y+25, r0
    ldi  r16, 0xd9
    ldd  r0, Y+29
    eor  r0, r16
    std  Y+29, r0
    ldi  r16, 0xe8
    ldd  r0, Y+24
    eor  r0, r16
    std  Y+24, r0
    brtc 1f
    sbiw r30, 4
1:
    ldd  r0, Z+2
    eor  r0, r25
    std  Z+2, r0
    ldd  r0, Z+14
    eor  r0, r26
    std  Z+14, r0
    ldd  r0, Z+46
    eor  r0, r26
    std  Z+46, r0
    ldd  r0, Z+34
    eor  r0, r27
    std  Z+34, r0
    ldi  r16, 0x05
    ldd  r0, Z+26
    eor  r0, r16
    std  Z+26, r0
    ldi  r16, 0x0b
    ldd  r0, Z+38
    eor  r0, r16
    std  Z+38, r0
    ldi  r16, 0x0d
    ldd  r0, Z+58
    eor  r0, r16
    std  Z+58, r0
    ldi  r16, 0x16
    ldd  r0, Z+50
    eor  r0, r16
    std  Z+50, r0
    ldi  r16, 0x2d
    ldd  r0, Z+62
    eor  r0, r16
    std  Z+62, r0
    ret
