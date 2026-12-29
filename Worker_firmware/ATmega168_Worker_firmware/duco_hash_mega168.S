/* Ultra-high-throughput avr5 SHA-1 engine for ATmega168 / 168A / 168P / 168PA (Worker 1.2.0).
 *
 * Architecture (Phase 4C):
 *   - Persistent 80-word message schedule `ducoW[80]` (320 B) + decade-collapsed Rounds 10..15
 *     in `ducoActiveBase[20]` + pre-folded `W[t] + K_t` for regime/decade-invariant words in Rounds 16..32.
 *   - Compact shared 10-round Majority block `.Lten_maj_sub` (t = 39..58), freeing >1.2 KB of Flash
 *     for comfortable UART0 (`urboot`) and Optiboot bootloader margin at only +14 cycles/hash.
 *   - Algebraic Round-70 7-byte dual-bound tail prefilter (`ducoCachedX75A`, `ducoCachedX75B`)
 *     with 2-stage tail verification and 54-word Belady MIN live-range `GF(2)` patchers.
 */
#include <avr/io.h>
#include "Worker.h"

#define ST_MINING 3

.section .bss.ducoMega168,"aw",@nobits
    .balign 4
.global ducoW
ducoW:
    .skip 320
ducoR10Base:
    .skip 20
ducoActiveBase:
    .skip 20
ducoNegKW15:
    .skip 2
ducoLiveWordPtr:
    .skip 2
ducoActiveWin:
    .skip 6
ducoUnitsWin:
    .skip 6
/* Placed 48 bytes ('0' == 48) before ducoDecTbl so (ducoDecTblM48 + TCNT0) == &ducoDecTbl[u]: */
ducoDecTblM48:
ducoDecadeWK:
    .skip 24
ducoReqA76:
    .skip 4
ducoTarget168:
    .skip 16
ducoCurCand:
    .skip 2
ducoUnitsPtr:
    .skip 2
/* Decade-precomputed single-bound Round-70 prefilter table:
 *   [0..9]=w70_0[u], [10..19]=x75[u], [20..29]=e77_0[u] */
ducoDecTbl:
    .skip 30
/* [0..3]=C79 (32-bit), [4..9]=[m78_0, c78_0, m77_0, c77_0, c76_0, c75_0] */
ducoTailConst:
    .skip 10
/* Base values at u='0' ONLY: [w70_0, w75_0, w76_0, w77_0, w78_0, W79_0..3] */
ducoTailBase:
    .skip 9
ducoSufLen:
    .skip 1
ducoBatchInit:
    .skip 1

.section .text.ducoMega168,"ax",@progbits
    .balign 2

.Lsha1_iv_rev:
    .long 0xc3d2e1f0
    .long 0x10325476
    .long 0x98badcfe
    .long 0xefcdab89
    .long 0x67452301

.Ltail9_deltas:
    .byte 0x88, 0x01, 0x89, 0x51, 0xc9, 0x10, 0x01, 0x00, 0x00
    .byte 0x99, 0x03, 0x9b, 0xf3, 0x5a, 0x30, 0x03, 0x00, 0x00
    .byte 0xba, 0x07, 0xbf, 0xb6, 0x7c, 0x70, 0x07, 0x00, 0x00
    .byte 0xfc, 0x0f, 0xf7, 0x3c, 0x30, 0xf0, 0x0f, 0x00, 0x00
    .byte 0xce, 0x09, 0xc1, 0xdb, 0x85, 0x90, 0x09, 0x00, 0x00
    .byte 0x00, 0x14, 0x00, 0x04, 0x29, 0x01, 0x00, 0x00, 0x10
    .byte 0x01, 0x3c, 0x01, 0x0c, 0x7a, 0x03, 0x00, 0x00, 0x30
    .byte 0x03, 0x6c, 0x03, 0x1d, 0xdd, 0x07, 0x00, 0x00, 0x70
    .byte 0x07, 0xcc, 0x07, 0x3f, 0x93, 0x0f, 0x00, 0x00, 0xf0
    .byte 0x04, 0xb4, 0x04, 0x26, 0x67, 0x09, 0x00, 0x00, 0x90
    .byte 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x10, 0x01
    .byte 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x30, 0x03
    .byte 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x70, 0x07
    .byte 0x00, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0xf0, 0x0f
    .byte 0x00, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x90, 0x09
    .byte 0xc0, 0x00, 0x00, 0x40, 0x80, 0x00, 0x10, 0x01, 0x00
    .byte 0x40, 0x00, 0x00, 0xc0, 0x80, 0x00, 0x30, 0x03, 0x00
    .byte 0x40, 0x00, 0x00, 0xc0, 0x80, 0x00, 0x70, 0x07, 0x00
    .byte 0x40, 0x00, 0x00, 0xc0, 0x80, 0x00, 0xf0, 0x0f, 0x00
    .byte 0xc0, 0x00, 0x00, 0x40, 0x80, 0x00, 0x90, 0x09, 0x00
    .byte 0x10, 0x69, 0x01, 0x89, 0x51, 0xc9, 0x29, 0x00, 0x80
    .byte 0x30, 0xba, 0x03, 0x9b, 0xf3, 0x5a, 0x7a, 0x00, 0x80
    .byte 0x70, 0x1d, 0x07, 0xbf, 0xb6, 0x7c, 0xdd, 0x00, 0x80
    .byte 0xf0, 0x52, 0x0f, 0xf7, 0x3c, 0x30, 0x93, 0x01, 0x80
    .byte 0x90, 0x26, 0x09, 0xc1, 0xdb, 0x85, 0x67, 0x01, 0x80
.Lstep9_offs:
    .byte 0, 9, 0, 18, 0, 9, 0, 27, 0
    .balign 2

.macro ror2_168 w
    mov r0, \w
    .rept 2
        lsr r0
        ror \w+3
        ror \w+2
        ror \w+1
        ror \w
    .endr
.endm

.macro rot_a_add_e168 a, e
    ror2_168 \a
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

.macro load_w_add168 e
    ld   r0, Z+
    add  \e, r0
    ld   r0, Z+
    adc  \e+1, r0
    ld   r0, Z+
    adc  \e+2, r0
    ld   r0, Z+
    adc  \e+3, r0
.endm

.macro load_wy_add168 e
    ld   r0, Y+
    add  \e, r0
    ld   r0, Y+
    adc  \e+1, r0
    ld   r0, Y+
    adc  \e+2, r0
    ld   r0, Y+
    adc  \e+3, r0
.endm

.macro load_wz_disp_add168 e, disp
    ldd  r0, Z+(\disp)+0
    add  \e, r0
    ldd  r0, Z+(\disp)+1
    adc  \e+1, r0
    ldd  r0, Z+(\disp)+2
    adc  \e+2, r0
    ldd  r0, Z+(\disp)+3
    adc  \e+3, r0
.endm

.macro ch_add168 b, c, d, accum, add_k0=1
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
        ld   r0, Z+
        sub  r22, r0
        ld   r0, Z+
        sbc  r23, r0
        sbci r24, hlo8(-0x5a827999)
        sbci r25, hhi8(-0x5a827999)
    .endif
    add  \accum,   r22
    adc  \accum+1, r23
    adc  \accum+2, r24
    adc  \accum+3, r25
.endm

.macro par_nok_add168 b, c, d, accum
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

.macro par_k_add168 b, c, d, accum, kconst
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

.macro maj_k2_add168 b, c, d, accum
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

.macro par_step168 kconst, a, b, c, d, e
    load_w_add168 \e
    par_k_add168 \a, \b, \c, \d, \kconst
    rot_a_add_e168 \a, \e
.endm

.macro maj_step168 a, b, c, d, e
    load_w_add168 \e
    maj_k2_add168 \a, \b, \c, \d
    rot_a_add_e168 \a, \e
.endm

.macro five_par168 kconst
    par_step168 \kconst,  2,  6, 10, 14, 18
    par_step168 \kconst, 18,  2,  6, 10, 14
    par_step168 \kconst, 14, 18,  2,  6, 10
    par_step168 \kconst, 10, 14, 18,  2,  6
    par_step168 \kconst,  6, 10, 14, 18,  2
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

    .balign 2
.global hydraPrepareJobAsm
.type hydraPrepareJobAsm,@function
hydraPrepareJobAsm:
    push r28
    push r29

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

    ldi  r30, lo8(.Lsha1_iv_rev)
    ldi  r31, hi8(.Lsha1_iv_rev)
    ldi  r28, lo8(ducoReqA76)
    ldi  r29, hi8(ducoReqA76)
    ldi  r18, 5
.Lprep_tloop:
    sbiw r26, 4
    ld   r22, X+
    lpm  r0, Z+
    sub  r22, r0
    ld   r23, X+
    lpm  r0, Z+
    sbc  r23, r0
    ld   r24, X+
    lpm  r0, Z+
    sbc  r24, r0
    ld   r25, X+
    lpm  r0, Z+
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
    ror2_168 22
4:  st   Y+, r22
    st   Y+, r23
    st   Y+, r24
    st   Y+, r25
    dec  r18
    breq 5f
    rjmp .Lprep_tloop
5:

    /* Precompute ducoTailConst[0..9] = [C79_0..3, m78_0, c78_0, m77_0, c77_0, c76_0, c75_0] */
    ldi  r30, lo8(ducoReqA76)
    ldi  r31, hi8(ducoReqA76)
    ldi  r28, lo8(ducoTailConst)
    ldi  r29, hi8(ducoTailConst)

    ldd  r2, Z+0
    ldd  r3, Z+1
    ldd  r4, Z+2
    ldd  r5, Z+3
    ror2_168 2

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
    std  Y+1, r19
    std  Y+2, r20
    std  Y+3, r21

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
    std  Y+4, r24               /* m78_0 */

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
    std  Y+5, r25               /* c78_0 */

    ldd  r24, Z+0
    std  Y+6, r24               /* m77_0 */
    mov  r25, r24
    subi r25, 0xD6
    std  Y+9, r25               /* c75_0 */

    mul  r10, r16
    mov  r24, r0
    mul  r13, r16
    or   r24, r1
    mov  r25, r6
    sub  r25, r24
    subi r25, 0xD6
    std  Y+7, r25               /* c77_0 */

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
    std  Y+8, r25               /* c76_0 */

    /* Run Rounds 0..9 once on fixed prefix ducoW[0..9] */
    ldi  r30, lo8(.Lsha1_iv_rev)
    ldi  r31, hi8(.Lsha1_iv_rev)
    ldi  r26, 2
    clr  r27
1:  lpm  r0, Z+
    st   X+, r0
    cpi  r26, 22
    brne 1b

    ldi  r30, lo8(ducoW)
    ldi  r31, hi8(ducoW)
    ldi  r28, 10
.Lprep_r0_9:
    load_w_add168 2
    ch_add168 14, 10, 6, 2, 1
    movw r22, 18
    movw r24, 20
    ror2_168 22
    lsr  r0
    ror  r25
    ror  r24
    ror  r23
    ror  r22
    add  r2, r25
    adc  r3, r22
    adc  r4, r23
    adc  r5, r24
    ror2_168 14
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
    ch_add168 14, 10, 6, 2, 1
    ror2_168 14
    ch_add168 18, 14, 10, 6, 1
    rot_a_add_e168 18, 2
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
    out  _SFR_IO_ADDR(TCNT0), r18
    ldi  r18, 1
    sts  ducoSufLen, r18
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
    sts  ducoNegKW15 + 0, r18
    ldi  r18, hi8(-(0x5a827999 + 0x0148))
    sts  ducoNegKW15 + 1, r18

    clr  r20
    call .Lrefresh_units_cache
    call .Lexpand64_and_fold
    call .Lrefresh_decade_base

    pop  r29
    pop  r28
    ret
.size hydraPrepareJobAsm, .-hydraPrepareJobAsm

/* --------------------------------------------------------------------------
 * uint8_t/cand hydraMineBatchAsm(uint16_t jobLimit [r25:r24])
 * -------------------------------------------------------------------------- */
.global hydraMineBatchAsm
.type hydraMineBatchAsm,@function
hydraMineBatchAsm:
    push r28
    push r29

    lds  r18, ducoCurCand + 0
    lds  r19, ducoCurCand + 1
    sub  r24, r18
    sbc  r25, r19
    ldi  r20, 16
    cpi  r24, 16
    cpc  r25, r1
    brsh 1f
    mov  r20, r24
    inc  r20
    ori  r20, 0x80
1:  sts  ducoBatchInit, r20
    andi r20, 0x7F
    out  _SFR_IO_ADDR(OCR0B), r20

    clt
    lds  r22, ducoSufLen
    cpi  r22, 5
    brne .Lbatch_hash_entry
    set

.Lbatch_hash_entry:
#if WDT_EN
    wdr
#endif
    ldi  r30, lo8(ducoActiveBase)
    ldi  r31, hi8(ducoActiveBase)
    .irp reg,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21
        ld r\reg, Z+
    .endr

    brts .Lhash_len5

    ch_add168 18, 2, 6, 10, 0
    rot_a_add_e168 18, 14

.Lhash_len5:
    movw r22, 18
    movw r24, 20
    .irp i,0,1,2,3
        eor 22+\i, 2+\i
        and 22+\i, 14+\i
        eor 22+\i, 2+\i
    .endr
    brts 1f
    subi r22, lo8(-0x5a827999)
    sbci r23, hi8(-0x5a827999)
    sbci r24, hlo8(-0x5a827999)
    sbci r25, hhi8(-0x5a827999)
1:  add  r6, r22
    adc  r7, r23
    adc  r8, r24
    adc  r9, r25
    rot_a_add_e168 14, 10

    ch_add168 10, 14, 18, 2, 1
    rot_a_add_e168 10, 6

    ch_add168 6, 10, 14, 18, 2
    rot_a_add_e168 6, 2

    ch_add168 2, 6, 10, 14, 0
    rot_a_add_e168 2, 18

    ldi  r30, lo8(ducoW + 64)
    ldi  r31, hi8(ducoW + 64)
    load_w_add168 14
    ch_add168 18, 2, 6, 10, 0
    rot_a_add_e168 18, 14

    brtc .Lrounds_17_32_le4
    rjmp .Lgo_len5_r17_32
.Lrounds_17_32_le4:
    load_w_add168 10
    ch_add168 14, 18, 2, 6, 1
    rot_a_add_e168 14, 10
    load_w_add168 6
    ch_add168 10, 14, 18, 2, 0
    rot_a_add_e168 10, 6
    load_w_add168 2
    par_nok_add168 6, 10, 14, 18
    rot_a_add_e168 6, 2
    sbis _SFR_IO_ADDR(GPIOR0), 1
    jmp  .Lbatch_abort
    load_w_add168 18
    par_k_add168 2, 6, 10, 14, 0x6ed9eba1
    rot_a_add_e168 2, 18
    load_w_add168 14
    par_nok_add168 18, 2, 6, 10
    rot_a_add_e168 18, 14
    load_w_add168 10
    par_nok_add168 14, 18, 2, 6
    rot_a_add_e168 14, 10
    load_w_add168 6
    par_k_add168 10, 14, 18, 2, 0x6ed9eba1
    rot_a_add_e168 10, 6
    load_w_add168 2
    par_nok_add168 6, 10, 14, 18
    rot_a_add_e168 6, 2
    load_w_add168 18
    par_k_add168 2, 6, 10, 14, 0x6ed9eba1
    rot_a_add_e168 2, 18
    load_w_add168 14
    par_k_add168 18, 2, 6, 10, 0x6ed9eba1
    rot_a_add_e168 18, 14
    load_w_add168 10
    par_nok_add168 14, 18, 2, 6
    rot_a_add_e168 14, 10
    load_w_add168 6
    par_k_add168 10, 14, 18, 2, 0x6ed9eba1
    rot_a_add_e168 10, 6
    load_w_add168 2
    par_k_add168 6, 10, 14, 18, 0x6ed9eba1
    rot_a_add_e168 6, 2
    load_w_add168 18
    par_nok_add168 2, 6, 10, 14
    rot_a_add_e168 2, 18
    load_w_add168 14
    par_k_add168 18, 2, 6, 10, 0x6ed9eba1
    rot_a_add_e168 18, 14
    load_w_add168 10
    par_k_add168 14, 18, 2, 6, 0x6ed9eba1
    rot_a_add_e168 14, 10
    rjmp .Lrounds_33_70

.Lgo_len5_r17_32:
.Lrounds_17_32_len5:
    ldi  r28, lo8(ducoDecadeWK)
    ldi  r29, hi8(ducoDecadeWK)
    load_wz_disp_add168 10, 0
    ch_add168 14, 18, 2, 6, 0
    rot_a_add_e168 14, 10
    load_wy_add168 6
    ch_add168 10, 14, 18, 2, 1
    rot_a_add_e168 10, 6
    load_wz_disp_add168 2, 8
    par_nok_add168 6, 10, 14, 18
    rot_a_add_e168 6, 2
    sbis _SFR_IO_ADDR(GPIOR0), 1
    jmp  .Lbatch_abort
    load_wz_disp_add168 18, 12
    par_nok_add168 2, 6, 10, 14
    rot_a_add_e168 2, 18
    load_wy_add168 14
    par_k_add168 18, 2, 6, 10, 0x6ed9eba1
    rot_a_add_e168 18, 14
    load_wz_disp_add168 10, 20
    par_nok_add168 14, 18, 2, 6
    rot_a_add_e168 14, 10
    load_wz_disp_add168 6, 24
    par_nok_add168 10, 14, 18, 2
    rot_a_add_e168 10, 6
    load_wy_add168 2
    par_k_add168 6, 10, 14, 18, 0x6ed9eba1
    rot_a_add_e168 6, 2
    load_wz_disp_add168 18, 32
    par_nok_add168 2, 6, 10, 14
    rot_a_add_e168 2, 18
    load_wy_add168 14
    par_k_add168 18, 2, 6, 10, 0x6ed9eba1
    rot_a_add_e168 18, 14
    load_wz_disp_add168 10, 40
    par_k_add168 14, 18, 2, 6, 0x6ed9eba1
    rot_a_add_e168 14, 10
    load_wz_disp_add168 6, 44
    par_nok_add168 10, 14, 18, 2
    rot_a_add_e168 10, 6
    load_wy_add168 2
    par_k_add168 6, 10, 14, 18, 0x6ed9eba1
    rot_a_add_e168 6, 2
    load_wz_disp_add168 18, 52
    par_k_add168 2, 6, 10, 14, 0x6ed9eba1
    rot_a_add_e168 2, 18
    load_wz_disp_add168 14, 56
    par_nok_add168 18, 2, 6, 10
    rot_a_add_e168 18, 14
    load_wy_add168 10
    par_k_add168 14, 18, 2, 6, 0x6ed9eba1
    rot_a_add_e168 14, 10
    ldi  r30, lo8(ducoW + 132)
    ldi  r31, hi8(ducoW + 132)

.Lrounds_33_70:
    /* Shared Rounds 33..38 (6 Parity K1 steps) */
    par_step168 0x6ed9eba1, 10, 14, 18,  2,  6
    par_step168 0x6ed9eba1,  6, 10, 14, 18,  2
    par_step168 0x6ed9eba1,  2,  6, 10, 14, 18
    par_step168 0x6ed9eba1, 18,  2,  6, 10, 14
    par_step168 0x6ed9eba1, 14, 18,  2,  6, 10
    par_step168 0x6ed9eba1, 10, 14, 18,  2,  6

    /* Rounds 39..58 (20 Majority K2 steps via 2x rcall .Lten_maj_sub) + Round 59 */
    sbis _SFR_IO_ADDR(GPIOR0), 1
    jmp  .Lbatch_abort
    rcall .Lten_maj_sub
    rcall .Lten_maj_sub
    par_step168 0xca62c1d6,  6, 10, 14, 18,  2

    /* Rounds 60..69 (10 Parity K3 steps), stopping at Round 70! */
    sbis _SFR_IO_ADDR(GPIOR0), 1
    jmp  .Lbatch_abort
    five_par168 0xca62c1d6
    five_par168 0xca62c1d6

    /* Single-bound Decade-Table Round-70 Prefilter (zero per-nonce tail maintenance!): */
    ldi  r26, 32
    mul  r2, r26
    mov  r22, r0
    mul  r5, r26
    or   r22, r1
    clr  r1
    in   r24, _SFR_IO_ADDR(TCNT0)
    ldi  r30, lo8(ducoDecTblM48)
    ldi  r31, hi8(ducoDecTblM48)
    add  r30, r24
    adc  r31, r1
    ld   r0, Z                  /* w70_0[u] */
    add  r22, r0
    add  r22, r18
    lsr  r22
    lsr  r22
    ldd  r24, Z+10              /* exact single-bound x75[u] */
    sub  r24, r22
    andi r24, 0x3F
    cpi  r24, 4
    brsh .Lafter_hash_miss
    jmp  .Ltail_r70_hit

.Labort_tramp:
    jmp  .Lbatch_abort
.Llast_tramp:
    jmp  .Lbatch_last_hash
.Lcarry_tramp:
    jmp  .Lstep_carry_slow

.Lafter_hash_miss:
    in   r18, _SFR_IO_ADDR(GPIOR0)
    cpi  r18, ST_MINING
    brne .Labort_tramp
    in   r18, _SFR_IO_ADDR(OCR0B)
    dec  r18
    out  _SFR_IO_ADDR(OCR0B), r18
    breq .Llast_tramp

.Ldo_step_plus1:
    in   r18, _SFR_IO_ADDR(TCNT0)
    cpi  r18, '9'
    breq .Lcarry_tramp
    mov  r22, r18
    inc  r18
    out  _SFR_IO_ADDR(TCNT0), r18
    eor  r22, r18

    /* Zero tail updates needed on intra-decade steps across ALL lengths L=1..5! */
    lds  r26, ducoLiveWordPtr + 0
    lds  r27, ducoLiveWordPtr + 1
4:  ld   r24, X
    subi r24, lo8(-1)
    st   X+, r24
    brne 5f
    mov  r24, r26
    andi r24, 3
    brne 4b
5:
    sbrc r22, 1
    rjmp .Ldisp_03_07_0f
.Lpatch_01:
    lds  r28, ducoActiveWin + 0
    lds  r29, ducoActiveWin + 0 + 1
    ldi  r16, 0x50
    ldd  r0, Y+60
    eor  r0, r16
    std  Y+60, r0
    ldi  r17, 0x02
    ldd  r0, Y+0
    eor  r0, r17
    std  Y+0, r0
    ldi  r18, 0x04
    ldd  r0, Y+12
    eor  r0, r18
    std  Y+12, r0
    ldd  r0, Y+44
    eor  r0, r18
    std  Y+44, r0
    ldi  r19, 0x0a
    ldd  r0, Y+24
    eor  r0, r19
    std  Y+24, r0
    ldi  r20, 0x06
    ldd  r0, Y+32
    eor  r0, r20
    std  Y+32, r0
    ldi  r21, 0x14
    ldd  r0, Y+36
    eor  r0, r21
    std  Y+36, r0
    ldi  r31, 0x28
    ldd  r0, Y+48
    eor  r0, r31
    std  Y+48, r0
    ldi  r31, 0x18
    ldd  r0, Y+56
    eor  r0, r31
    std  Y+56, r0
    adiw r28, 63
    ldi  r22, 0x10
    ldd  r0, Y+5
    eor  r0, r22
    std  Y+5, r0
    ldd  r0, Y+13
    eor  r0, r22
    std  Y+13, r0
    ldd  r0, Y+37
    eor  r0, r22
    std  Y+37, r0
    ldd  r0, Y+45
    eor  r0, r22
    std  Y+45, r0
    ldd  r0, Y+57
    eor  r0, r22
    std  Y+57, r0
    ldd  r0, Y+61
    eor  r0, r22
    std  Y+61, r0
    ldi  r23, 0x40
    ldd  r0, Y+21
    eor  r0, r23
    std  Y+21, r0
    ldd  r0, Y+29
    eor  r0, r23
    std  Y+29, r0
    ldi  r24, 0x08
    ldd  r0, Y+1
    eor  r0, r24
    std  Y+1, r0
    ldd  r0, Y+25
    eor  r0, r24
    std  Y+25, r0
    ldi  r25, 0x64
    ldd  r0, Y+17
    eor  r0, r25
    std  Y+17, r0
    ldi  r26, 0x9c
    ldd  r0, Y+33
    eor  r0, r26
    std  Y+33, r0
    ldi  r27, 0x90
    ldd  r0, Y+41
    eor  r0, r27
    std  Y+41, r0
    ldi  r30, 0x88
    ldd  r0, Y+49
    eor  r0, r30
    std  Y+49, r0
    ldi  r31, 0xa0
    ldd  r0, Y+9
    eor  r0, r31
    std  Y+9, r0
    adiw r28, 63
    ldd  r0, Y+14
    eor  r0, r16
    std  Y+14, r0
    ldd  r0, Y+38
    eor  r0, r16
    std  Y+38, r0
    ldd  r0, Y+46
    eor  r0, r16
    std  Y+46, r0
    ldd  r0, Y+10
    eor  r0, r30
    std  Y+10, r0
    ldd  r0, Y+22
    eor  r0, r22
    std  Y+22, r0
    ldd  r0, Y+30
    eor  r0, r22
    std  Y+30, r0
    ldi  r31, 0x68
    ldd  r0, Y+2
    eor  r0, r31
    std  Y+2, r0
    ldi  r31, 0xc8
    ldd  r0, Y+18
    eor  r0, r31
    std  Y+18, r0
    ldi  r31, 0xa8
    ldd  r0, Y+26
    eor  r0, r31
    std  Y+26, r0
    ldi  r31, 0xe8
    ldd  r0, Y+34
    eor  r0, r31
    std  Y+34, r0
    adiw r28, 15
    ldd  r0, Y+51
    eor  r0, r22
    std  Y+51, r0
    ldi  r31, 0x80
    ldd  r0, Y+59
    eor  r0, r31
    std  Y+59, r0
    lds  r28, ducoActiveWin + 2
    lds  r29, ducoActiveWin + 2 + 1
    ldd  r0, Y+48
    eor  r0, r17
    std  Y+48, r0
    ldi  r16, 0x01
    ldd  r0, Y+36
    eor  r0, r16
    std  Y+36, r0
    ldd  r0, Y+56
    eor  r0, r16
    std  Y+56, r0
    ldi  r30, 0x05
    ldd  r0, Y+60
    eor  r0, r30
    std  Y+60, r0
    adiw r28, 63
    ldd  r0, Y+9
    eor  r0, r19
    std  Y+9, r0
    ldd  r0, Y+17
    eor  r0, r20
    std  Y+17, r0
    ldd  r0, Y+21
    eor  r0, r21
    std  Y+21, r0
    ldd  r0, Y+29
    eor  r0, r18
    std  Y+29, r0
    ldd  r0, Y+49
    eor  r0, r24
    std  Y+49, r0
    ldd  r0, Y+5
    eor  r0, r16
    std  Y+5, r0
    ldd  r0, Y+13
    eor  r0, r16
    std  Y+13, r0
    ldd  r0, Y+37
    eor  r0, r16
    std  Y+37, r0
    ldi  r18, 0x11
    ldd  r0, Y+53
    eor  r0, r18
    std  Y+53, r0
    ldd  r0, Y+61
    eor  r0, r18
    std  Y+61, r0
    ldi  r31, 0x29
    ldd  r0, Y+33
    eor  r0, r31
    std  Y+33, r0
    ldi  r31, 0x19
    ldd  r0, Y+41
    eor  r0, r31
    std  Y+41, r0
    ldi  r31, 0x51
    ldd  r0, Y+45
    eor  r0, r31
    std  Y+45, r0
    ldi  r31, 0xa1
    ldd  r0, Y+57
    eor  r0, r31
    std  Y+57, r0
    adiw r28, 30
    ldd  r0, Y+39
    eor  r0, r23
    std  Y+39, r0
    ldd  r0, Y+47
    eor  r0, r23
    std  Y+47, r0
    ldd  r0, Y+55
    eor  r0, r22
    std  Y+55, r0
    ldd  r0, Y+63
    eor  r0, r22
    std  Y+63, r0
    ldd  r0, Y+35
    eor  r0, r25
    std  Y+35, r0
    ldd  r0, Y+51
    eor  r0, r26
    std  Y+51, r0
    ldd  r0, Y+59
    eor  r0, r27
    std  Y+59, r0
    ldi  r31, 0x09
    ldd  r0, Y+43
    eor  r0, r31
    std  Y+43, r0
    lds  r28, ducoActiveWin + 4
    lds  r29, ducoActiveWin + 4 + 1
    ldd  r0, Y+36
    eor  r0, r16
    std  Y+36, r0
    ldd  r0, Y+56
    eor  r0, r16
    std  Y+56, r0
    ldd  r0, Y+48
    eor  r0, r17
    std  Y+48, r0
    ldd  r0, Y+60
    eor  r0, r30
    std  Y+60, r0
    rjmp .Lpatch_fast_epilogue

.Ldisp_03_07_0f:
    sbrs r22, 2
    rjmp .Lpatch_03
    sbrc r22, 3
    rjmp .Lpatch_0f
.Lpatch_07:
    lds  r28, ducoActiveWin + 0
    lds  r29, ducoActiveWin + 0 + 1
    ldi  r16, 0xb0
    ldd  r0, Y+60
    eor  r0, r16
    std  Y+60, r0
    ldi  r17, 0x1c
    ldd  r0, Y+12
    eor  r0, r17
    std  Y+12, r0
    ldi  r18, 0x36
    ldd  r0, Y+24
    eor  r0, r18
    std  Y+24, r0
    ldi  r19, 0x6c
    ldd  r0, Y+36
    eor  r0, r19
    std  Y+36, r0
    ldd  r0, Y+44
    eor  r0, r17
    std  Y+44, r0
    ldi  r31, 0x0e
    ldd  r0, Y+0
    eor  r0, r31
    std  Y+0, r0
    ldi  r31, 0x12
    ldd  r0, Y+32
    eor  r0, r31
    std  Y+32, r0
    ldi  r31, 0xd8
    ldd  r0, Y+48
    eor  r0, r31
    std  Y+48, r0
    ldi  r31, 0x48
    ldd  r0, Y+56
    eor  r0, r31
    std  Y+56, r0
    adiw r28, 63
    ldi  r17, 0x70
    ldd  r0, Y+5
    eor  r0, r17
    std  Y+5, r0
    ldd  r0, Y+13
    eor  r0, r17
    std  Y+13, r0
    ldd  r0, Y+37
    eor  r0, r17
    std  Y+37, r0
    ldd  r0, Y+45
    eor  r0, r17
    std  Y+45, r0
    ldd  r0, Y+57
    eor  r0, r17
    std  Y+57, r0
    ldd  r0, Y+61
    eor  r0, r17
    std  Y+61, r0
    ldi  r20, 0xc0
    ldd  r0, Y+21
    eor  r0, r20
    std  Y+21, r0
    ldd  r0, Y+29
    eor  r0, r20
    std  Y+29, r0
    ldi  r21, 0x38
    ldd  r0, Y+1
    eor  r0, r21
    std  Y+1, r0
    ldi  r22, 0x3c
    ldd  r0, Y+17
    eor  r0, r22
    std  Y+17, r0
    ldd  r0, Y+25
    eor  r0, r21
    std  Y+25, r0
    ldi  r21, 0xd4
    ldd  r0, Y+33
    eor  r0, r21
    std  Y+33, r0
    ldi  r23, 0xb8
    ldd  r0, Y+49
    eor  r0, r23
    std  Y+49, r0
    ldi  r31, 0x60
    ldd  r0, Y+9
    eor  r0, r31
    std  Y+9, r0
    ldi  r31, 0xf0
    ldd  r0, Y+41
    eor  r0, r31
    std  Y+41, r0
    adiw r28, 63
    ldd  r0, Y+14
    eor  r0, r16
    std  Y+14, r0
    ldd  r0, Y+38
    eor  r0, r16
    std  Y+38, r0
    ldd  r0, Y+46
    eor  r0, r16
    std  Y+46, r0
    ldd  r0, Y+10
    eor  r0, r23
    std  Y+10, r0
    ldd  r0, Y+22
    eor  r0, r17
    std  Y+22, r0
    ldd  r0, Y+30
    eor  r0, r17
    std  Y+30, r0
    ldi  r31, 0x18
    ldd  r0, Y+2
    eor  r0, r31
    std  Y+2, r0
    ldi  r31, 0x78
    ldd  r0, Y+18
    eor  r0, r31
    std  Y+18, r0
    ldi  r31, 0x58
    ldd  r0, Y+26
    eor  r0, r31
    std  Y+26, r0
    ldi  r31, 0x98
    ldd  r0, Y+34
    eor  r0, r31
    std  Y+34, r0
    adiw r28, 15
    ldd  r0, Y+51
    eor  r0, r17
    std  Y+51, r0
    ldi  r31, 0x80
    ldd  r0, Y+59
    eor  r0, r31
    std  Y+59, r0
    lds  r28, ducoActiveWin + 2
    lds  r29, ducoActiveWin + 2 + 1
    ldi  r16, 0x01
    ldd  r0, Y+12
    eor  r0, r16
    std  Y+12, r0
    ldd  r0, Y+32
    eor  r0, r16
    std  Y+32, r0
    ldd  r0, Y+44
    eor  r0, r16
    std  Y+44, r0
    ldi  r23, 0x03
    ldd  r0, Y+24
    eor  r0, r23
    std  Y+24, r0
    ldi  r24, 0x06
    ldd  r0, Y+36
    eor  r0, r24
    std  Y+36, r0
    ldi  r25, 0x0d
    ldd  r0, Y+48
    eor  r0, r25
    std  Y+48, r0
    ldi  r26, 0x04
    ldd  r0, Y+56
    eor  r0, r26
    std  Y+56, r0
    ldi  r27, 0x1b
    ldd  r0, Y+60
    eor  r0, r27
    std  Y+60, r0
    adiw r28, 63
    ldd  r0, Y+9
    eor  r0, r18
    std  Y+9, r0
    ldd  r0, Y+21
    eor  r0, r19
    std  Y+21, r0
    ldd  r0, Y+1
    eor  r0, r23
    std  Y+1, r0
    ldd  r0, Y+25
    eor  r0, r23
    std  Y+25, r0
    ldi  r18, 0x07
    ldd  r0, Y+5
    eor  r0, r18
    std  Y+5, r0
    ldd  r0, Y+13
    eor  r0, r18
    std  Y+13, r0
    ldd  r0, Y+37
    eor  r0, r18
    std  Y+37, r0
    ldi  r18, 0x76
    ldd  r0, Y+53
    eor  r0, r18
    std  Y+53, r0
    ldd  r0, Y+61
    eor  r0, r18
    std  Y+61, r0
    ldi  r31, 0x13
    ldd  r0, Y+17
    eor  r0, r31
    std  Y+17, r0
    ldi  r31, 0x1d
    ldd  r0, Y+29
    eor  r0, r31
    std  Y+29, r0
    ldi  r31, 0xdd
    ldd  r0, Y+33
    eor  r0, r31
    std  Y+33, r0
    ldi  r31, 0x4c
    ldd  r0, Y+41
    eor  r0, r31
    std  Y+41, r0
    ldi  r31, 0xb7
    ldd  r0, Y+45
    eor  r0, r31
    std  Y+45, r0
    ldi  r31, 0x3a
    ldd  r0, Y+49
    eor  r0, r31
    std  Y+49, r0
    ldi  r31, 0x67
    ldd  r0, Y+57
    eor  r0, r31
    std  Y+57, r0
    adiw r28, 30
    ldd  r0, Y+39
    eor  r0, r20
    std  Y+39, r0
    ldd  r0, Y+47
    eor  r0, r20
    std  Y+47, r0
    ldd  r0, Y+55
    eor  r0, r17
    std  Y+55, r0
    ldd  r0, Y+63
    eor  r0, r17
    std  Y+63, r0
    ldd  r0, Y+35
    eor  r0, r22
    std  Y+35, r0
    ldd  r0, Y+51
    eor  r0, r21
    std  Y+51, r0
    ldi  r31, 0x3f
    ldd  r0, Y+43
    eor  r0, r31
    std  Y+43, r0
    ldi  r31, 0xf3
    ldd  r0, Y+59
    eor  r0, r31
    std  Y+59, r0
    lds  r28, ducoActiveWin + 4
    lds  r29, ducoActiveWin + 4 + 1
    ldd  r0, Y+12
    eor  r0, r16
    std  Y+12, r0
    ldd  r0, Y+32
    eor  r0, r16
    std  Y+32, r0
    ldd  r0, Y+44
    eor  r0, r16
    std  Y+44, r0
    ldd  r0, Y+24
    eor  r0, r23
    std  Y+24, r0
    ldd  r0, Y+36
    eor  r0, r24
    std  Y+36, r0
    ldd  r0, Y+48
    eor  r0, r25
    std  Y+48, r0
    ldd  r0, Y+56
    eor  r0, r26
    std  Y+56, r0
    ldd  r0, Y+60
    eor  r0, r27
    std  Y+60, r0
    rjmp .Lpatch_fast_epilogue

.Lpatch_03:
    lds  r28, ducoActiveWin + 0
    lds  r29, ducoActiveWin + 0 + 1
    ldi  r16, 0xf0
    ldd  r0, Y+60
    eor  r0, r16
    std  Y+60, r0
    ldi  r17, 0x0c
    ldd  r0, Y+12
    eor  r0, r17
    std  Y+12, r0
    ldd  r0, Y+44
    eor  r0, r17
    std  Y+44, r0
    ldi  r18, 0x1e
    ldd  r0, Y+24
    eor  r0, r18
    std  Y+24, r0
    ldi  r19, 0x0a
    ldd  r0, Y+32
    eor  r0, r19
    std  Y+32, r0
    ldi  r20, 0x3c
    ldd  r0, Y+36
    eor  r0, r20
    std  Y+36, r0
    ldi  r31, 0x06
    ldd  r0, Y+0
    eor  r0, r31
    std  Y+0, r0
    ldi  r31, 0x78
    ldd  r0, Y+48
    eor  r0, r31
    std  Y+48, r0
    ldi  r31, 0x28
    ldd  r0, Y+56
    eor  r0, r31
    std  Y+56, r0
    adiw r28, 63
    ldi  r21, 0x30
    ldd  r0, Y+5
    eor  r0, r21
    std  Y+5, r0
    ldd  r0, Y+13
    eor  r0, r21
    std  Y+13, r0
    ldd  r0, Y+37
    eor  r0, r21
    std  Y+37, r0
    ldd  r0, Y+45
    eor  r0, r21
    std  Y+45, r0
    ldd  r0, Y+57
    eor  r0, r21
    std  Y+57, r0
    ldd  r0, Y+61
    eor  r0, r21
    std  Y+61, r0
    ldi  r22, 0xc0
    ldd  r0, Y+21
    eor  r0, r22
    std  Y+21, r0
    ldd  r0, Y+29
    eor  r0, r22
    std  Y+29, r0
    ldi  r23, 0x18
    ldd  r0, Y+1
    eor  r0, r23
    std  Y+1, r0
    ldi  r24, 0xac
    ldd  r0, Y+17
    eor  r0, r24
    std  Y+17, r0
    ldd  r0, Y+25
    eor  r0, r23
    std  Y+25, r0
    ldi  r23, 0xa4
    ldd  r0, Y+33
    eor  r0, r23
    std  Y+33, r0
    ldi  r25, 0x98
    ldd  r0, Y+49
    eor  r0, r25
    std  Y+49, r0
    ldi  r31, 0xe0
    ldd  r0, Y+9
    eor  r0, r31
    std  Y+9, r0
    ldi  r31, 0xb0
    ldd  r0, Y+41
    eor  r0, r31
    std  Y+41, r0
    adiw r28, 63
    ldd  r0, Y+14
    eor  r0, r16
    std  Y+14, r0
    ldd  r0, Y+38
    eor  r0, r16
    std  Y+38, r0
    ldd  r0, Y+46
    eor  r0, r16
    std  Y+46, r0
    ldd  r0, Y+10
    eor  r0, r25
    std  Y+10, r0
    ldd  r0, Y+22
    eor  r0, r21
    std  Y+22, r0
    ldd  r0, Y+30
    eor  r0, r21
    std  Y+30, r0
    ldi  r31, 0xb8
    ldd  r0, Y+2
    eor  r0, r31
    std  Y+2, r0
    ldi  r31, 0x58
    ldd  r0, Y+18
    eor  r0, r31
    std  Y+18, r0
    ldi  r31, 0xf8
    ldd  r0, Y+26
    eor  r0, r31
    std  Y+26, r0
    ldi  r31, 0x38
    ldd  r0, Y+34
    eor  r0, r31
    std  Y+34, r0
    adiw r28, 15
    ldd  r0, Y+51
    eor  r0, r21
    std  Y+51, r0
    ldi  r31, 0x80
    ldd  r0, Y+59
    eor  r0, r31
    std  Y+59, r0
    lds  r28, ducoActiveWin + 2
    lds  r29, ducoActiveWin + 2 + 1
    ldi  r16, 0x03
    ldd  r0, Y+36
    eor  r0, r16
    std  Y+36, r0
    ldi  r25, 0x01
    ldd  r0, Y+24
    eor  r0, r25
    std  Y+24, r0
    ldi  r26, 0x07
    ldd  r0, Y+48
    eor  r0, r26
    std  Y+48, r0
    ldi  r27, 0x02
    ldd  r0, Y+56
    eor  r0, r27
    std  Y+56, r0
    ldi  r30, 0x0f
    ldd  r0, Y+60
    eor  r0, r30
    std  Y+60, r0
    adiw r28, 63
    ldd  r0, Y+9
    eor  r0, r18
    std  Y+9, r0
    ldd  r0, Y+17
    eor  r0, r19
    std  Y+17, r0
    ldd  r0, Y+21
    eor  r0, r20
    std  Y+21, r0
    ldd  r0, Y+29
    eor  r0, r17
    std  Y+29, r0
    ldd  r0, Y+5
    eor  r0, r16
    std  Y+5, r0
    ldd  r0, Y+13
    eor  r0, r16
    std  Y+13, r0
    ldd  r0, Y+37
    eor  r0, r16
    std  Y+37, r0
    ldd  r0, Y+1
    eor  r0, r25
    std  Y+1, r0
    ldd  r0, Y+25
    eor  r0, r25
    std  Y+25, r0
    ldi  r17, 0x33
    ldd  r0, Y+53
    eor  r0, r17
    std  Y+53, r0
    ldd  r0, Y+61
    eor  r0, r17
    std  Y+61, r0
    ldi  r31, 0x7a
    ldd  r0, Y+33
    eor  r0, r31
    std  Y+33, r0
    ldi  r31, 0x2a
    ldd  r0, Y+41
    eor  r0, r31
    std  Y+41, r0
    ldi  r31, 0xf3
    ldd  r0, Y+45
    eor  r0, r31
    std  Y+45, r0
    ldi  r31, 0x19
    ldd  r0, Y+49
    eor  r0, r31
    std  Y+49, r0
    ldi  r31, 0xe3
    ldd  r0, Y+57
    eor  r0, r31
    std  Y+57, r0
    adiw r28, 30
    ldd  r0, Y+39
    eor  r0, r22
    std  Y+39, r0
    ldd  r0, Y+47
    eor  r0, r22
    std  Y+47, r0
    ldd  r0, Y+55
    eor  r0, r21
    std  Y+55, r0
    ldd  r0, Y+63
    eor  r0, r21
    std  Y+63, r0
    ldd  r0, Y+35
    eor  r0, r24
    std  Y+35, r0
    ldd  r0, Y+51
    eor  r0, r23
    std  Y+51, r0
    ldi  r31, 0x1b
    ldd  r0, Y+43
    eor  r0, r31
    std  Y+43, r0
    ldi  r31, 0xb1
    ldd  r0, Y+59
    eor  r0, r31
    std  Y+59, r0
    lds  r28, ducoActiveWin + 4
    lds  r29, ducoActiveWin + 4 + 1
    ldd  r0, Y+24
    eor  r0, r25
    std  Y+24, r0
    ldd  r0, Y+36
    eor  r0, r16
    std  Y+36, r0
    ldd  r0, Y+48
    eor  r0, r26
    std  Y+48, r0
    ldd  r0, Y+56
    eor  r0, r27
    std  Y+56, r0
    ldd  r0, Y+60
    eor  r0, r30
    std  Y+60, r0
    rjmp .Lpatch_fast_epilogue

.Lpatch_0f:
    lds  r28, ducoActiveWin + 0
    lds  r29, ducoActiveWin + 0 + 1
    ldi  r16, 0x30
    ldd  r0, Y+60
    eor  r0, r16
    std  Y+60, r0
    ldi  r17, 0x3c
    ldd  r0, Y+12
    eor  r0, r17
    std  Y+12, r0
    ldi  r18, 0x66
    ldd  r0, Y+24
    eor  r0, r18
    std  Y+24, r0
    ldi  r19, 0xcc
    ldd  r0, Y+36
    eor  r0, r19
    std  Y+36, r0
    ldd  r0, Y+44
    eor  r0, r17
    std  Y+44, r0
    ldi  r31, 0x1e
    ldd  r0, Y+0
    eor  r0, r31
    std  Y+0, r0
    ldi  r31, 0x22
    ldd  r0, Y+32
    eor  r0, r31
    std  Y+32, r0
    ldi  r31, 0x98
    ldd  r0, Y+48
    eor  r0, r31
    std  Y+48, r0
    ldi  r31, 0x88
    ldd  r0, Y+56
    eor  r0, r31
    std  Y+56, r0
    adiw r28, 63
    ldi  r17, 0xf0
    ldd  r0, Y+5
    eor  r0, r17
    std  Y+5, r0
    ldd  r0, Y+13
    eor  r0, r17
    std  Y+13, r0
    ldd  r0, Y+37
    eor  r0, r17
    std  Y+37, r0
    ldd  r0, Y+45
    eor  r0, r17
    std  Y+45, r0
    ldd  r0, Y+57
    eor  r0, r17
    std  Y+57, r0
    ldd  r0, Y+61
    eor  r0, r17
    std  Y+61, r0
    ldi  r20, 0xc0
    ldd  r0, Y+21
    eor  r0, r20
    std  Y+21, r0
    ldd  r0, Y+29
    eor  r0, r20
    std  Y+29, r0
    ldi  r21, 0x78
    ldd  r0, Y+1
    eor  r0, r21
    std  Y+1, r0
    ldi  r22, 0x1c
    ldd  r0, Y+17
    eor  r0, r22
    std  Y+17, r0
    ldd  r0, Y+25
    eor  r0, r21
    std  Y+25, r0
    ldi  r21, 0x34
    ldd  r0, Y+33
    eor  r0, r21
    std  Y+33, r0
    ldi  r23, 0xf8
    ldd  r0, Y+49
    eor  r0, r23
    std  Y+49, r0
    ldi  r31, 0x60
    ldd  r0, Y+9
    eor  r0, r31
    std  Y+9, r0
    ldi  r31, 0x70
    ldd  r0, Y+41
    eor  r0, r31
    std  Y+41, r0
    adiw r28, 63
    ldd  r0, Y+14
    eor  r0, r16
    std  Y+14, r0
    ldd  r0, Y+38
    eor  r0, r16
    std  Y+38, r0
    ldd  r0, Y+46
    eor  r0, r16
    std  Y+46, r0
    ldd  r0, Y+10
    eor  r0, r23
    std  Y+10, r0
    ldd  r0, Y+22
    eor  r0, r17
    std  Y+22, r0
    ldd  r0, Y+30
    eor  r0, r17
    std  Y+30, r0
    ldi  r31, 0x58
    ldd  r0, Y+2
    eor  r0, r31
    std  Y+2, r0
    ldi  r31, 0x38
    ldd  r0, Y+18
    eor  r0, r31
    std  Y+18, r0
    ldi  r31, 0x18
    ldd  r0, Y+26
    eor  r0, r31
    std  Y+26, r0
    ldi  r31, 0xd8
    ldd  r0, Y+34
    eor  r0, r31
    std  Y+34, r0
    adiw r28, 15
    ldd  r0, Y+51
    eor  r0, r17
    std  Y+51, r0
    ldi  r31, 0x80
    ldd  r0, Y+59
    eor  r0, r31
    std  Y+59, r0
    lds  r28, ducoActiveWin + 2
    lds  r29, ducoActiveWin + 2 + 1
    ldi  r16, 0x03
    ldd  r0, Y+12
    eor  r0, r16
    std  Y+12, r0
    ldd  r0, Y+44
    eor  r0, r16
    std  Y+44, r0
    ldi  r23, 0x01
    ldd  r0, Y+0
    eor  r0, r23
    std  Y+0, r0
    ldi  r24, 0x06
    ldd  r0, Y+24
    eor  r0, r24
    std  Y+24, r0
    ldi  r25, 0x02
    ldd  r0, Y+32
    eor  r0, r25
    std  Y+32, r0
    ldi  r26, 0x0c
    ldd  r0, Y+36
    eor  r0, r26
    std  Y+36, r0
    ldi  r27, 0x19
    ldd  r0, Y+48
    eor  r0, r27
    std  Y+48, r0
    ldi  r30, 0x08
    ldd  r0, Y+56
    eor  r0, r30
    std  Y+56, r0
    mov  r2, r30
    ldi  r30, 0x33
    ldd  r0, Y+60
    eor  r0, r30
    std  Y+60, r0
    adiw r28, 63
    ldd  r0, Y+9
    eor  r0, r18
    std  Y+9, r0
    ldd  r0, Y+21
    eor  r0, r19
    std  Y+21, r0
    ldi  r18, 0x0f
    ldd  r0, Y+5
    eor  r0, r18
    std  Y+5, r0
    ldd  r0, Y+13
    eor  r0, r18
    std  Y+13, r0
    ldd  r0, Y+37
    eor  r0, r18
    std  Y+37, r0
    ldi  r18, 0x07
    ldd  r0, Y+1
    eor  r0, r18
    std  Y+1, r0
    ldd  r0, Y+25
    eor  r0, r18
    std  Y+25, r0
    ldi  r18, 0x3f
    ldd  r0, Y+29
    eor  r0, r18
    std  Y+29, r0
    ldd  r0, Y+45
    eor  r0, r18
    std  Y+45, r0
    ldi  r18, 0xfc
    ldd  r0, Y+53
    eor  r0, r18
    std  Y+53, r0
    ldd  r0, Y+61
    eor  r0, r18
    std  Y+61, r0
    ldi  r31, 0x20
    ldd  r0, Y+17
    eor  r0, r31
    std  Y+17, r0
    ldi  r31, 0x93
    ldd  r0, Y+33
    eor  r0, r31
    std  Y+33, r0
    ldi  r31, 0x81
    ldd  r0, Y+41
    eor  r0, r31
    std  Y+41, r0
    ldi  r31, 0x7d
    ldd  r0, Y+49
    eor  r0, r31
    std  Y+49, r0
    ldi  r31, 0x6f
    ldd  r0, Y+57
    eor  r0, r31
    std  Y+57, r0
    adiw r28, 30
    ldd  r0, Y+39
    eor  r0, r20
    std  Y+39, r0
    ldd  r0, Y+47
    eor  r0, r20
    std  Y+47, r0
    ldd  r0, Y+55
    eor  r0, r17
    std  Y+55, r0
    ldd  r0, Y+63
    eor  r0, r17
    std  Y+63, r0
    ldd  r0, Y+35
    eor  r0, r22
    std  Y+35, r0
    ldd  r0, Y+51
    eor  r0, r21
    std  Y+51, r0
    ldi  r17, 0x77
    ldd  r0, Y+43
    eor  r0, r17
    std  Y+43, r0
    ldd  r0, Y+59
    eor  r0, r17
    std  Y+59, r0
    lds  r28, ducoActiveWin + 4
    lds  r29, ducoActiveWin + 4 + 1
    ldd  r0, Y+12
    eor  r0, r16
    std  Y+12, r0
    ldd  r0, Y+44
    eor  r0, r16
    std  Y+44, r0
    ldd  r0, Y+0
    eor  r0, r23
    std  Y+0, r0
    ldd  r0, Y+24
    eor  r0, r24
    std  Y+24, r0
    ldd  r0, Y+32
    eor  r0, r25
    std  Y+32, r0
    ldd  r0, Y+36
    eor  r0, r26
    std  Y+36, r0
    ldd  r0, Y+48
    eor  r0, r27
    std  Y+48, r0
    ldd  r0, Y+56
    eor  r0, r2
    std  Y+56, r0
    ldd  r0, Y+60
    eor  r0, r30
    std  Y+60, r0
.Lpatch_fast_epilogue:
    in   r18, _SFR_IO_ADDR(OCR0B)
    sbrc r18, 6
    ret
    sbrc r18, 7
    rjmp .Lbatch_continue_ret
    jmp  .Lbatch_hash_entry
.Lnext_in_batch:
    in   r18, _SFR_IO_ADDR(OCR0B)
    sbrc r18, 7
    rjmp .Lbatch_continue_ret
    jmp  .Lbatch_hash_entry

.Lbatch_last_hash:
    lds  r20, ducoBatchInit
    sbrs r20, 7
    rjmp .Lbatch_finish_16
    andi r20, 0x7F
    dec  r20
    lds  r24, ducoCurCand + 0
    lds  r25, ducoCurCand + 1
    add  r24, r20
    adc  r25, r1
    sts  ducoCurCand + 0, r24
    sts  ducoCurCand + 1, r25
    ldi  r22, 2
    pop  r29
    pop  r28
    ret

.Lbatch_finish_16:
    lds  r24, ducoCurCand + 0
    lds  r25, ducoCurCand + 1
    subi r24, lo8(-16)
    sbci r25, hi8(-16)
    sts  ducoCurCand + 0, r24
    sts  ducoCurCand + 1, r25
    ldi  r18, 0x80
    out  _SFR_IO_ADDR(OCR0B), r18
    jmp  .Ldo_step_plus1

.Lbatch_continue_ret:
    lds  r24, ducoCurCand + 0
    lds  r25, ducoCurCand + 1
.Lbatch_abort:
    clr  r22
    pop  r29
    pop  r28
    ret

/* --------------------------------------------------------------------------
 * Shared 10-round Majority subroutine (t = 39..48 and t = 49..58):
 * Reclaims 1,232 bytes of Flash for bootloader margin at +14 cycles/hash.
 * -------------------------------------------------------------------------- */
.Lten_maj_sub:
    maj_step168  6, 10, 14, 18,  2
    maj_step168  2,  6, 10, 14, 18
    maj_step168 18,  2,  6, 10, 14
    maj_step168 14, 18,  2,  6, 10
    maj_step168 10, 14, 18,  2,  6
    maj_step168  6, 10, 14, 18,  2
    maj_step168  2,  6, 10, 14, 18
    maj_step168 18,  2,  6, 10, 14
    maj_step168 14, 18,  2,  6, 10
    maj_step168 10, 14, 18,  2,  6
    ret

/* Two-Stage Tail Verification Path (~7.0% pass Round-70 prefilter): */
.Ltail_r70_hit:
    /* Stage A: Expand W[70..72] (3 words), run Rounds 70..71, check exact 6-bit Round-72 E77_0! */
    ldi  r30, lo8(ducoW + 216)
    ldi  r31, hi8(ducoW + 216)
    ldi  r27, 3
    rcall .Lexpand_z_loop

    ldi  r30, lo8(ducoW + 280)
    ldi  r31, hi8(ducoW + 280)
    par_step168 0xca62c1d6,  2,  6, 10, 14, 18
    par_step168 0xca62c1d6, 18,  2,  6, 10, 14

    ldi  r26, 32
    mul  r14, r26
    mov  r22, r0
    mul  r17, r26
    or   r22, r1
    clr  r1
    ld   r0, Z                  /* W[72]_0 */
    add  r22, r0
    add  r22, r10
    lsr  r22
    lsr  r22
    in   r24, _SFR_IO_ADDR(TCNT0)
    ldi  r30, lo8(ducoDecTblM48)
    ldi  r31, hi8(ducoDecTblM48)
    add  r30, r24
    adc  r31, r1
    ldd  r0, Z+20
    eor  r22, r0
    andi r22, 0x3F
    breq .Ltail_stage_b
    jmp  .Lafter_hash_miss

.Ltail_stage_b:
    /* Stage B (~1.56% of candidates): Expand W[73..79] (7 words), run Rounds 72..75, check 32-bit A_76 */
    ldi  r30, lo8(ducoW + 228)
    ldi  r31, hi8(ducoW + 228)
    ldi  r27, 7
    rcall .Lexpand_z_loop

    ldi  r30, lo8(ducoW + 288)
    ldi  r31, hi8(ducoW + 288)
    rcall .Lthree_par_k3_14_10_6
    par_step168 0xca62c1d6,  2,  6, 10, 14, 18

    lds  r0, ducoReqA76 + 0
    cp   r18, r0
    lds  r0, ducoReqA76 + 1
    cpc  r19, r0
    lds  r0, ducoReqA76 + 2
    cpc  r20, r0
    lds  r0, ducoReqA76 + 3
    cpc  r21, r0
    breq 1f
    jmp  .Lafter_hash_miss

1:  par_step168 0xca62c1d6, 18,  2,  6, 10, 14
    rcall .Lthree_par_k3_14_10_6

    ldi  r26, lo8(ducoTarget168)
    ldi  r27, hi8(ducoTarget168)
    ldi  r30, 18
    clr  r31
2:  sbiw r30, 4
    ld   r0, X+
    ld   r22, Z+
    cp   r0, r22
    brne .La76_false_pos
    ld   r0, X+
    ld   r22, Z+
    cp   r0, r22
    brne .La76_false_pos
    ld   r0, X+
    ld   r22, Z+
    cp   r0, r22
    brne .La76_false_pos
    ld   r0, X+
    ld   r22, Z+
    cp   r0, r22
    brne .La76_false_pos
    sbiw r30, 4
    cpi  r30, 2
    brne 2b

    lds  r20, ducoBatchInit
    andi r20, 0x7F
    in   r18, _SFR_IO_ADDR(OCR0B)
    sub  r20, r18
    lds  r24, ducoCurCand + 0
    lds  r25, ducoCurCand + 1
    add  r24, r20
    adc  r25, r1
    sts  ducoCurCand + 0, r24
    sts  ducoCurCand + 1, r25
    ldi  r22, 1
    pop  r29
    pop  r28
    ret
.La76_false_pos:
    jmp  .Lafter_hash_miss

.Lthree_par_k3_14_10_6:
    par_step168 0xca62c1d6, 14, 18,  2,  6, 10
    par_step168 0xca62c1d6, 10, 14, 18,  2,  6
    par_step168 0xca62c1d6,  6, 10, 14, 18,  2
    ret

/* Applies 9-byte delta from .Ltail9_deltas[r20][delta_idx(r22)] into ducoTailBase[0..8] on higher-digit carries.
 * Preserves r20, r21, r22, X (r26:r27)! */
.Lapply_tail9_carry:
    clr  r24
    cpi  r22, 0x01
    breq 1f
    inc  r24
    cpi  r22, 0x03
    breq 1f
    inc  r24
    cpi  r22, 0x07
    breq 1f
    inc  r24
    cpi  r22, 0x0F
    breq 1f
    inc  r24
1:  ldi  r25, 5
    mul  r20, r25
    add  r0, r24
    ldi  r25, 9
    mul  r0, r25
    mov  r24, r0
    clr  r1
    ldi  r30, lo8(.Ltail9_deltas)
    ldi  r31, hi8(.Ltail9_deltas)
    add  r30, r24
    adc  r31, r1

    ldi  r28, lo8(ducoTailBase)
    ldi  r29, hi8(ducoTailBase)
    .irp k,0,1,2,3,4,5,6,7,8
        lpm  r0, Z+
        ldd  r24, Y+\k
        eor  r24, r0
        std  Y+\k, r24
    .endr
    ret

/* Builds all 10 decade entries in ducoDecTbl[0..29] ([w70_0[u], x75[u], e77_0[u]]) in registers!
 * Includes specialized fast-skip of invariant bytes in L==3 (100..999) and L==4 (1000..9999). */
.Lbuild_decade_tbl:
    ldi  r30, lo8(ducoTailBase)
    ldi  r31, hi8(ducoTailBase)
    .irp reg,2,3,4,5,6,7,8,9,10
        ld r\reg, Z+
    .endr
    ldi  r30, lo8(ducoTailConst)
    ldi  r31, hi8(ducoTailConst)
    .irp reg,11,12,13,14,15,16,17,18,19,20
        ld r\reg, Z+
    .endr

    ldi  r28, lo8(ducoDecTbl)
    ldi  r29, hi8(ducoDecTbl)
    ldi  r26, lo8(.Lstep9_offs)
    ldi  r27, hi8(.Lstep9_offs)
    ldi  r22, 10

.Ldec_tbl_loop:
    mov  r23, r11
    sub  r23, r7
    mov  r24, r12
    sbc  r24, r8
    mov  r24, r13
    sbc  r24, r9
    mov  r25, r14
    sbc  r25, r10

    mov  r0,  r15               /* m78_0 */
    eor  r0,  r23
    mov  r24, r16               /* c78_0 (preserved!) */
    sub  r24, r0
    sub  r24, r6                /* r24 = e78_0 */

    mov  r0,  r17               /* m77_0 (preserved!) */
    eor  r0,  r23
    eor  r0,  r24
    mov  r30, r18               /* c77_0 */
    sub  r30, r0
    sub  r30, r5                /* r30 = e77_0 */
    std  Y+20, r30
    std  Y+0,  r2               /* w70_0[u] */

    ldi  r21, 4
    mul  r23, r21
    mov  r31, r0
    mul  r25, r21
    or   r31, r1                /* r31 = rol2_e79_0 */

    ldi  r21, 128
    mul  r23, r21
    mov  r23, r0
    mul  r25, r21
    or   r23, r1                /* r23 = rol7_e79_0 */

    eor  r31, r24
    eor  r31, r30
    mov  r25, r19               /* c76_0 */
    sub  r25, r31
    sub  r25, r4                /* r25 = e76_0 */

    ldi  r21, 4
    mul  r24, r21               /* r0 = (e78_0 << 2) & 0xFC */
    eor  r25, r30
    andi r25, 0xFC
    eor  r25, r0
    mov  r24, r20               /* c75_0 */
    sub  r24, r23
    sub  r24, r25
    sub  r24, r3                /* r24 = x75[u] */
    std  Y+10, r24
    adiw r28, 1

    dec  r22
    brne 1f
    rjmp .Ldec_tbl_done
1:
    movw r30, r26
    lpm  r24, Z+
    movw r26, r30

    lds  r21, ducoSufLen
    cpi  r21, 3
    breq .Ldec_step_l3
    cpi  r21, 4
    breq .Ldec_step_l4

    dec  r21
    ldi  r25, 45
    mul  r21, r25
    mov  r25, r0
    clr  r1
    ldi  r30, lo8(.Ltail9_deltas)
    ldi  r31, hi8(.Ltail9_deltas)
    add  r30, r25
    adc  r31, r1
    add  r30, r24
    adc  r31, r1
    .irp reg,2,3,4,5,6,7,8,9,10
        lpm  r0, Z+
        eor  r\reg, r0
    .endr
    rjmp .Ldec_tbl_loop

.Ldec_step_l3:
    ldi  r30, lo8(.Ltail9_deltas + 90 + 4)
    ldi  r31, hi8(.Ltail9_deltas + 90 + 4)
    add  r30, r24
    clr  r0
    adc  r31, r0
    lpm  r0, Z+
    eor  r6, r0
    adiw r30, 2
    lpm  r0, Z+
    eor  r9, r0
    lpm  r0, Z+
    eor  r10, r0
    rjmp .Ldec_tbl_loop

.Ldec_step_l4:
    ldi  r30, lo8(.Ltail9_deltas + 135)
    ldi  r31, hi8(.Ltail9_deltas + 135)
    add  r30, r24
    clr  r0
    adc  r31, r0
    lpm  r0, Z+
    eor  r2, r0
    adiw r30, 2
    lpm  r0, Z+
    eor  r5, r0
    lpm  r0, Z+
    eor  r6, r0
    adiw r30, 1
    lpm  r0, Z+
    eor  r8, r0
    lpm  r0, Z+
    eor  r9, r0
    rjmp .Ldec_tbl_loop

.Ldec_tbl_done:
    clr  r1
    ret

/* 10% Carry / Length-grow path (ducoTailBase stays at u='0', so ZERO units-wrap needed on ducoTailBase!) */
.Lstep_carry_slow:
    ldi  r18, '0'
    out  _SFR_IO_ADDR(TCNT0), r18
    lds  r26, ducoUnitsPtr + 0
    lds  r27, ducoUnitsPtr + 1
    st   X, r18

    rcall .Lpatch_09

    lds  r21, ducoSufLen
    mov  r20, r21
    dec  r20
.Lcarry_higher_loop:
    dec  r20
    brmi .Lgrow_len
    rcall .Lptr_suf_lane
    ld   r18, X
    cpi  r18, '9'
    brne 0f
    rjmp .Lwrap_higher_nine
0:
    mov  r22, r18
    inc  r18
    st   X, r18
    eor  r22, r18
    rcall .Lapply_tail9_carry
    rcall .Lsetup_patch_win

    in   r18, _SFR_IO_ADDR(OCR0B)
    ori  r18, 0x40
    out  _SFR_IO_ADDR(OCR0B), r18

    sbrs r22, 1
    rjmp .Lhi_p01
    sbrs r22, 2
    rjmp .Lhi_p03
    sbrs r22, 3
    rjmp .Lhi_p07
    call .Lpatch_0f
    rjmp .Lcarry_done_refresh
.Lhi_p01:
    call .Lpatch_01
    rjmp .Lcarry_done_refresh
.Lhi_p03:
    call .Lpatch_03
    rjmp .Lcarry_done_refresh
.Lhi_p07:
    call .Lpatch_07

.Lcarry_done_refresh:
    in   r18, _SFR_IO_ADDR(OCR0B)
    andi r18, ~0x40
    out  _SFR_IO_ADDR(OCR0B), r18

    ldi  r30, lo8(ducoUnitsWin)
    ldi  r31, hi8(ducoUnitsWin)
    ldi  r26, lo8(ducoActiveWin)
    ldi  r27, hi8(ducoActiveWin)
    ldi  r18, 6
1:  ld   r0, Z+
    st   X+, r0
    dec  r18
    brne 1b

    rcall .Lrefresh_decade_base
    rjmp .Lnext_in_batch

.Lwrap_higher_nine:
    ldi  r18, '0'
    st   X, r18
    push r20
    push r21
    ldi  r22, 0x09
    rcall .Lapply_tail9_carry
    rcall .Lsetup_patch_win
    rcall .Lpatch_09
    pop  r21
    pop  r20
    rjmp .Lcarry_higher_loop

.Lgrow_len:
    ldi  r18, '1'
    sts  ducoW + 43, r18
    mov  r20, r21
    rcall .Lptr_suf_lane
    ldi  r18, '0'
    st   X, r18
    inc  r20
    rcall .Lptr_suf_lane
    ldi  r18, 0x80
    st   X, r18

    mov  r20, r21
    inc  r21
    sts  ducoSufLen, r21
    cpi  r21, 5
    brne 2f
    set
2:  rcall .Lrefresh_units_cache

    lds  r18, ducoW + 60
    subi r18, lo8(-8)
    sts  ducoW + 60, r18

    lds  r18, ducoNegKW15 + 0
    lds  r19, ducoNegKW15 + 1
    subi r18, 8
    sbci r19, 0
    sts  ducoNegKW15 + 0, r18
    sts  ducoNegKW15 + 1, r19

    lds  r18, ducoSufLen
    cpi  r18, 4
    brne 1f
    lds  r19, ducoActiveBase + 15
    subi r19, 0x80
    sts  ducoActiveBase + 15, r19
1:
    rcall .Lexpand64_and_fold
    rcall .Lrefresh_decade_base
    jmp  .Lnext_in_batch

.Lsetup_patch_win:
    ldi  r24, lo8(ducoW + 64)
    ldi  r25, hi8(ducoW + 64)
    ldi  r18, 3
    cpi  r20, 4
    brne 1f
    adiw r24, 4
    rjmp 2f
1:  sub  r18, r20
2:  ldi  r28, lo8(ducoActiveWin)
    ldi  r29, hi8(ducoActiveWin)

    mov  r19, r18
    andi r19, 3
    movw r26, r24
    add  r26, r19
    adc  r27, r1
    adiw r26, 8
    st   Y+, r26
    st   Y+, r27

    inc  r18
    mov  r19, r18
    andi r19, 3
    movw r26, r24
    add  r26, r19
    adc  r27, r1
    adiw r26, 56
    st   Y+, r26
    st   Y+, r27

    inc  r18
    mov  r19, r18
    andi r19, 3
    movw r26, r24
    add  r26, r19
    adc  r27, r1
    subi r26, lo8(-152)
    sbci r27, hi8(-152)
    st   Y+, r26
    st   Y+, r27
    ret

.Lrefresh_units_cache:
    push r20
    rcall .Lptr_suf_lane
    sts  ducoUnitsPtr + 0, r26
    sts  ducoUnitsPtr + 1, r27
    rcall .Lsetup_patch_win
    ldi  r30, lo8(ducoActiveWin)
    ldi  r31, hi8(ducoActiveWin)
    ldi  r26, lo8(ducoUnitsWin)
    ldi  r27, hi8(ducoUnitsWin)
    ldi  r18, 6
1:  ld   r0, Z+
    st   X+, r0
    dec  r18
    brne 1b
    pop  r20

    cpi  r20, 4
    breq .Llive_ptr_len5
    ldi  r18, 3
    sub  r18, r20
    ldi  r26, lo8(ducoActiveBase + 16)
    ldi  r27, hi8(ducoActiveBase + 16)
    add  r26, r18
    adc  r27, r1
    sts  ducoLiveWordPtr + 0, r26
    sts  ducoLiveWordPtr + 1, r27
    ret
.Llive_ptr_len5:
    ldi  r26, lo8(ducoActiveBase + 15)
    ldi  r27, hi8(ducoActiveBase + 15)
    sts  ducoLiveWordPtr + 0, r26
    sts  ducoLiveWordPtr + 1, r27
    ret

.Lrefresh_decade_base:
    rcall .Lbuild_decade_tbl
    lds  r18, ducoSufLen
    cpi  r18, 5
    breq .Lrefresh_dec_len5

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
    ld   r18, Z+
    ld   r0,  Y+
    adc  r18, r0
    st   X+,  r18
    ld   r18, Z+
    ld   r0,  Y+
    adc  r18, r0
    st   X+,  r18
    ld   r18, Z+
    ld   r0,  Y+
    adc  r18, r0
    st   X+,  r18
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
    .irp reg,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21
        ld r\reg, Z+
    .endr

    ldi  r30, lo8(ducoW + 40)
    ldi  r31, hi8(ducoW + 40)
    ld   r0, Z+
    add  r18, r0
    ld   r0, Z+
    adc  r19, r0
    ld   r0, Z+
    adc  r20, r0
    ld   r0, Z+
    adc  r21, r0

    adiw r30, 2
    ld   r0, Z+
    add  r16, r0
    ld   r0, Z
    adc  r17, r0

    ch_add168 18, 2, 6, 10, 0
    rot_a_add_e168 18, 14

    movw r22, r6
    movw r24, r8
    subi r22, lo8(-0x5a827999)
    sbci r23, hi8(-0x5a827999)
    sbci r24, hlo8(-0x5a827999)
    sbci r25, hhi8(-0x5a827999)

    ldi  r28, lo8(ducoActiveBase)
    ldi  r29, hi8(ducoActiveBase)
    .irp reg,2,3,4,5, 22,23,24,25, 10,11,12,13, 14,15,16,17, 18,19,20,21
        st Y+, r\reg
    .endr
    ret

.Lexpand64_and_fold:
    ldi  r30, lo8(ducoW)
    ldi  r31, hi8(ducoW)
    ldi  r27, 64
    rcall .Lexpand_z_loop

    lds  r0, ducoW + 280
    sts  ducoTailBase + 0, r0
    lds  r0, ducoW + 300
    sts  ducoTailBase + 1, r0
    lds  r0, ducoW + 304
    sts  ducoTailBase + 2, r0
    lds  r0, ducoW + 308
    sts  ducoTailBase + 3, r0
    lds  r0, ducoW + 312
    sts  ducoTailBase + 4, r0
    lds  r0, ducoW + 316
    sts  ducoTailBase + 5, r0
    lds  r0, ducoW + 317
    sts  ducoTailBase + 6, r0
    lds  r0, ducoW + 318
    sts  ducoTailBase + 7, r0
    lds  r0, ducoW + 319
    sts  ducoTailBase + 8, r0

    ldi  r30, lo8(ducoW + 64)
    ldi  r31, hi8(ducoW + 64)
    fold_z_k  0, 0x5a827999
    fold_z_k  4, 0x5a827999
    fold_z_k 16, 0x6ed9eba1
    fold_z_k 28, 0x6ed9eba1

    lds  r18, ducoSufLen
    cpi  r18, 5
    breq 1f
    fold_z_k 12, 0x5a827999
    fold_z_k 24, 0x6ed9eba1
    fold_z_k 36, 0x6ed9eba1
    fold_z_k 48, 0x6ed9eba1
    fold_z_k 60, 0x6ed9eba1
1:  ret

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
    mov  r24, r20
    subi r24, lo8(-40)
    ldi  r25, 3
    eor  r24, r25
    ldi  r26, lo8(ducoW)
    ldi  r27, hi8(ducoW)
    add  r26, r24
    adc  r27, r1
    ret

.Lpatch_09:
    lds  r28, ducoActiveWin + 0
    lds  r29, ducoActiveWin + 0 + 1
    ldi  r16, 0xd0
    ldd  r0, Y+60
    eor  r0, r16
    std  Y+60, r0
    ldi  r17, 0x24
    ldd  r0, Y+12
    eor  r0, r17
    std  Y+12, r0
    ldi  r18, 0x5a
    ldd  r0, Y+24
    eor  r0, r18
    std  Y+24, r0
    ldi  r19, 0xb4
    ldd  r0, Y+36
    eor  r0, r19
    std  Y+36, r0
    ldd  r0, Y+44
    eor  r0, r17
    std  Y+44, r0
    ldi  r31, 0x12
    ldd  r0, Y+0
    eor  r0, r31
    std  Y+0, r0
    ldi  r31, 0x36
    ldd  r0, Y+32
    eor  r0, r31
    std  Y+32, r0
    ldi  r31, 0x68
    ldd  r0, Y+48
    eor  r0, r31
    std  Y+48, r0
    ldi  r31, 0xd8
    ldd  r0, Y+56
    eor  r0, r31
    std  Y+56, r0
    adiw r28, 63
    ldi  r17, 0x90
    ldd  r0, Y+5
    eor  r0, r17
    std  Y+5, r0
    ldd  r0, Y+13
    eor  r0, r17
    std  Y+13, r0
    ldd  r0, Y+37
    eor  r0, r17
    std  Y+37, r0
    ldd  r0, Y+45
    eor  r0, r17
    std  Y+45, r0
    ldd  r0, Y+57
    eor  r0, r17
    std  Y+57, r0
    ldd  r0, Y+61
    eor  r0, r17
    std  Y+61, r0
    ldi  r20, 0x40
    ldd  r0, Y+21
    eor  r0, r20
    std  Y+21, r0
    ldd  r0, Y+29
    eor  r0, r20
    std  Y+29, r0
    ldi  r21, 0x48
    ldd  r0, Y+1
    eor  r0, r21
    std  Y+1, r0
    ldi  r22, 0x44
    ldd  r0, Y+17
    eor  r0, r22
    std  Y+17, r0
    ldd  r0, Y+25
    eor  r0, r21
    std  Y+25, r0
    ldi  r21, 0x7c
    ldd  r0, Y+33
    eor  r0, r21
    std  Y+33, r0
    ldi  r23, 0xc8
    ldd  r0, Y+49
    eor  r0, r23
    std  Y+49, r0
    ldi  r31, 0xa0
    ldd  r0, Y+9
    eor  r0, r31
    std  Y+9, r0
    ldi  r31, 0x10
    ldd  r0, Y+41
    eor  r0, r31
    std  Y+41, r0
    adiw r28, 63
    ldd  r0, Y+14
    eor  r0, r16
    std  Y+14, r0
    ldd  r0, Y+38
    eor  r0, r16
    std  Y+38, r0
    ldd  r0, Y+46
    eor  r0, r16
    std  Y+46, r0
    ldd  r0, Y+10
    eor  r0, r23
    std  Y+10, r0
    ldd  r0, Y+22
    eor  r0, r17
    std  Y+22, r0
    ldd  r0, Y+30
    eor  r0, r17
    std  Y+30, r0
    ldi  r31, 0x28
    ldd  r0, Y+2
    eor  r0, r31
    std  Y+2, r0
    ldi  r31, 0x88
    ldd  r0, Y+18
    eor  r0, r31
    std  Y+18, r0
    ldi  r31, 0xe8
    ldd  r0, Y+26
    eor  r0, r31
    std  Y+26, r0
    ldi  r31, 0xa8
    ldd  r0, Y+34
    eor  r0, r31
    std  Y+34, r0
    adiw r28, 15
    ldd  r0, Y+51
    eor  r0, r17
    std  Y+51, r0
    ldi  r31, 0x80
    ldd  r0, Y+59
    eor  r0, r31
    std  Y+59, r0
    lds  r28, ducoActiveWin + 2
    lds  r29, ducoActiveWin + 2 + 1
    ldi  r16, 0x02
    ldd  r0, Y+12
    eor  r0, r16
    std  Y+12, r0
    ldd  r0, Y+44
    eor  r0, r16
    std  Y+44, r0
    ldi  r23, 0x01
    ldd  r0, Y+0
    eor  r0, r23
    std  Y+0, r0
    ldi  r24, 0x05
    ldd  r0, Y+24
    eor  r0, r24
    std  Y+24, r0
    ldi  r25, 0x03
    ldd  r0, Y+32
    eor  r0, r25
    std  Y+32, r0
    ldi  r26, 0x0b
    ldd  r0, Y+36
    eor  r0, r26
    std  Y+36, r0
    ldi  r27, 0x16
    ldd  r0, Y+48
    eor  r0, r27
    std  Y+48, r0
    ldi  r30, 0x0d
    ldd  r0, Y+56
    eor  r0, r30
    std  Y+56, r0
    mov  r2, r30
    ldi  r30, 0x2d
    ldd  r0, Y+60
    eor  r0, r30
    std  Y+60, r0
    adiw r28, 63
    ldd  r0, Y+9
    eor  r0, r18
    std  Y+9, r0
    ldd  r0, Y+21
    eor  r0, r19
    std  Y+21, r0
    ldi  r18, 0x09
    ldd  r0, Y+5
    eor  r0, r18
    std  Y+5, r0
    ldd  r0, Y+13
    eor  r0, r18
    std  Y+13, r0
    ldd  r0, Y+37
    eor  r0, r18
    std  Y+37, r0
    ldi  r18, 0x04
    ldd  r0, Y+1
    eor  r0, r18
    std  Y+1, r0
    ldd  r0, Y+25
    eor  r0, r18
    std  Y+25, r0
    ldi  r18, 0x9b
    ldd  r0, Y+53
    eor  r0, r18
    std  Y+53, r0
    ldd  r0, Y+61
    eor  r0, r18
    std  Y+61, r0
    ldi  r31, 0x35
    ldd  r0, Y+17
    eor  r0, r31
    std  Y+17, r0
    ldi  r31, 0x26
    ldd  r0, Y+29
    eor  r0, r31
    std  Y+29, r0
    ldi  r31, 0x67
    ldd  r0, Y+33
    eor  r0, r31
    std  Y+33, r0
    ldi  r31, 0xd4
    ldd  r0, Y+41
    eor  r0, r31
    std  Y+41, r0
    ldi  r31, 0xd9
    ldd  r0, Y+45
    eor  r0, r31
    std  Y+45, r0
    ldi  r31, 0x4f
    ldd  r0, Y+49
    eor  r0, r31
    std  Y+49, r0
    ldi  r31, 0xa9
    ldd  r0, Y+57
    eor  r0, r31
    std  Y+57, r0
    adiw r28, 30
    ldd  r0, Y+39
    eor  r0, r20
    std  Y+39, r0
    ldd  r0, Y+47
    eor  r0, r20
    std  Y+47, r0
    ldd  r0, Y+55
    eor  r0, r17
    std  Y+55, r0
    ldd  r0, Y+63
    eor  r0, r17
    std  Y+63, r0
    ldd  r0, Y+35
    eor  r0, r22
    std  Y+35, r0
    ldd  r0, Y+51
    eor  r0, r21
    std  Y+51, r0
    ldi  r31, 0x41
    ldd  r0, Y+43
    eor  r0, r31
    std  Y+43, r0
    ldi  r31, 0x14
    ldd  r0, Y+59
    eor  r0, r31
    std  Y+59, r0
    lds  r28, ducoActiveWin + 4
    lds  r29, ducoActiveWin + 4 + 1
    ldd  r0, Y+12
    eor  r0, r16
    std  Y+12, r0
    ldd  r0, Y+44
    eor  r0, r16
    std  Y+44, r0
    ldd  r0, Y+0
    eor  r0, r23
    std  Y+0, r0
    ldd  r0, Y+24
    eor  r0, r24
    std  Y+24, r0
    ldd  r0, Y+32
    eor  r0, r25
    std  Y+32, r0
    ldd  r0, Y+36
    eor  r0, r26
    std  Y+36, r0
    ldd  r0, Y+48
    eor  r0, r27
    std  Y+48, r0
    ldd  r0, Y+56
    eor  r0, r2
    std  Y+56, r0
    ldd  r0, Y+60
    eor  r0, r30
    std  Y+60, r0
    ret
.size hydraMineBatchAsm, .-hydraMineBatchAsm
