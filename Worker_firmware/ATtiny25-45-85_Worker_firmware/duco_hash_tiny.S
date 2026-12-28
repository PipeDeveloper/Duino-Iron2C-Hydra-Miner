/* Scalable avr25 SHA-1 engine for ATtiny25 / ATtiny45 / ATtiny85 (+ simavr_check).
 * Selected via TINY_PROFILE in Config.h / Profile.h:
 *   - TINY_PROFILE == 25 : <= 2 KB Flash / 95 B Global RAM (64 B workspace + 20 B target + 11 B USI state)
 *   - TINY_PROFILE == 45 : <= 4 KB Flash / 135 B Global RAM (incremental GF(2) W[16..31] + 64B stack scratch, 113 B .bss)
 *   - TINY_PROFILE == 85 : <= 8 KB Flash / 372 B Global RAM (compiled 5-cycle GF(2) patchers + 10-round fused blocks, 350 B .bss)
 */
#include <avr/io.h>
#include "Profile.h"

.section .bss.ducoTiny,"aw",@nobits
.global ducoW
#if TINY_PROFILE == 85
ducoW:
    .skip 308
ducoR10Base:
    .skip 20
ducoTarget85:
    .skip 16
ducoReqA76:
    .skip 4
ducoCurCand:
    .skip 2
#elif TINY_PROFILE == 45
ducoW:
    .skip 64
ducoState10:
    .skip 20
ducoTargetRev:
    .skip 16
ducoReqA76:
    .skip 4
ducoSufBE:
    .skip 6
ducoCurCand:
    .skip 2
ducoCurW15Lo:
    .skip 1
#else
ducoW:
    .skip 64
ducoTarget25:
    .skip 20
#endif

.section .text.ducoTiny,"ax",@progbits
    .balign 2

.Lsha1_iv_rev:
    .long 0xc3d2e1f0
    .long 0x10325476
    .long 0x98badcfe
    .long 0xefcdab89
    .long 0x67452301

/* ============================================================================
 * PROFILE 25: ATtiny25 ULTRA-COMPACT (<= 2 KB Flash / 95 B Global SRAM = 74.2%)
 * ============================================================================ */
#if TINY_PROFILE == 25

.Lsha1_k:
    .long 0x5a827999
    .long 0x6ed9eba1
    .long 0x8f1bbcdc
    .long 0xca62c1d6
    .balign 2

.global hydraPrepareJobAsm
.type hydraPrepareJobAsm,@function
hydraPrepareJobAsm:
    push r28
    push r29

    ldi  r26, lo8(ducoW)
    ldi  r27, hi8(ducoW)
    ldi  r22, 10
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

    /* X points to the original 20-byte wire digest. Keep every byte
     * separate from the 64-byte message workspace during processing. */
    ldi  r28, lo8(ducoTarget25)
    ldi  r29, hi8(ducoTarget25)
    ldi  r18, 20
2:  ld   r0, X+
    st   Y+, r0
    dec  r18
    brne 2b

    pop  r29
    pop  r28
    ret
.size hydraPrepareJobAsm, .-hydraPrepareJobAsm

.global hydraCheckNonceAsm
.type hydraCheckNonceAsm,@function
hydraCheckNonceAsm:
    /* The assembly-only USI caller does not keep Y live across this
     * call. Reserve those two stack bytes for interrupts on ATtiny25.
     * The auxiliary C++ caller still needs the AVR ABI save/restore. */
#if !defined(USIDR)
    push r28
    push r29
#endif

    /* Format r25:r24 in decimal ASCII using r2..r6 as temporary digit buffer (0 stack bytes) */
    ldi  r26, lo8(ducoW + 40)
    ldi  r27, hi8(ducoW + 40)
    ldi  r18, 24
1:  st   X+, r1
    dec  r18
    brne 1b

    ldi  r28, 2
    clr  r29
    clr  r21
.Ldiv10_next25:
    clr  r22
    ldi  r18, 16
2:  lsl  r24
    rol  r25
    rol  r22
    cpi  r22, 10
    brlo 3f
    subi r22, 10
    inc  r24
3:  dec  r18
    brne 2b
    subi r22, lo8(-48)
    st   Y+, r22
    inc  r21
    mov  r18, r24
    or   r18, r25
    brne .Ldiv10_next25

    clr  r20
4:  ld   r23, -Y
    rcall .Lstore_suffix_byte25
    cp   r20, r21
    brne 4b

    ldi  r23, 0x80
    rcall .Lstore_suffix_byte25

    lsl  r21
    lsl  r21
    lsl  r21
    subi r21, lo8(-0x40)
    ldi  r20, 1
    ldi  r26, lo8(ducoW + 60)
    ldi  r27, hi8(ducoW + 60)
    st   X+, r21
    st   X,  r20

    /* Load SHA-1 IV into r2..r21 */
    ldi  r30, lo8(.Lsha1_iv_rev)
    ldi  r31, hi8(.Lsha1_iv_rev)
    ldi  r26, 2
    clr  r27
5:  lpm  r0, Z+
    st   X+, r0
    cpi  r26, 22
    brne 5b

    clr  r28
    ldi  r29, 80
    rjmp .Lrun25

.Lstore_suffix_byte25:
    ldi  r26, 3
    eor  r26, r20
    clr  r27
    subi r26, lo8(-(ducoW + 40))
    sbci r27, hi8(-(ducoW + 40))
    st   X, r23
    inc  r20
    ret

.Labort25:
    clr  r29
    rjmp .Lexit25

.Lrun25:
    sbis _SFR_IO_ADDR(GPIOR0), 1
    rjmp .Labort25
    mov  r30, r28
    rcall .Lload_slot25
    cpi  r28, 16
    brlo .Ladd_w25
    rcall .Lxor3_25
    lsl  r22
    rol  r23
    rol  r24
    rol  r25
    adc  r22, r1
    sbis _SFR_IO_ADDR(GPIOR0), 1
    rjmp .Labort25
    st   Z+, r22
    st   Z+, r23
    st   Z+, r24
    st   Z+, r25

.Ladd_w25:
    add  r2, r22
    adc  r3, r23
    adc  r4, r24
    adc  r5, r25

    ldi  r30, 6
    clr  r31
.Lf_loop25:
    mov  r22, r23
    mov  r23, r24
    mov  r24, r25
    ldd  r25, Z+4
    ldd  r26, Z+8
    ld   r0,  Z+
    clr  r27
    cpi  r28, 20
    brsh 1f
    eor  r25, r0
    and  r25, r26
    eor  r25, r0
    rjmp 3f
1:  ldi  r27, 4
    cpi  r28, 40
    brlo 2f
    ldi  r27, 12
    cpi  r28, 60
    brsh 2f
    eor  r26, r25
    eor  r0,  r25
    and  r26, r0
    eor  r25, r26
    ldi  r27, 8
    rjmp 3f
2:  eor  r25, r26
    eor  r25, r0
3:  cpi  r30, 10
    brne .Lf_loop25

    add  r2, r22
    adc  r3, r23
    adc  r4, r24
    adc  r5, r25

    ldi  r30, lo8(.Lsha1_k)
    ldi  r31, hi8(.Lsha1_k)
    add  r30, r27
    adc  r31, r1
    lpm  r0, Z+
    add  r2, r0
    lpm  r0, Z+
    adc  r3, r0
    lpm  r0, Z+
    adc  r4, r0
    lpm  r0, Z+
    adc  r5, r0

    movw r22, r18
    movw r24, r20
    ldi  r26, 3
4:  mov  r0, r22
    lsr  r0
    ror  r25
    ror  r24
    ror  r23
    ror  r22
    dec  r26
    brne 4b
    add  r2, r25
    adc  r3, r22
    adc  r4, r23
    adc  r5, r24

    mov  r0, r14
    lsr  r0
    ror  r17
    ror  r16
    ror  r15
    ror  r14
    lsr  r0
    ror  r17
    ror  r16
    ror  r15
    ror  r14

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

    inc  r28
    cp   r28, r29
    brsh 5f
    rjmp .Lrun25
5:  /* Finalize all five SHA-1 words. The registers hold E..A in
     * little-endian order. Restart the carry at each word boundary. */
    ldi  r30, lo8(.Lsha1_iv_rev)
    ldi  r31, hi8(.Lsha1_iv_rev)
    ldi  r26, 2
    clr  r27
.Lword25:
    ldi  r23, 4
    clc
.Lbyte25:
    lpm  r0, Z+
    ld   r22, X
    adc  r22, r0
    st   X+, r22
    dec  r23
    brne .Lbyte25
    cpi  r26, 22
    brne .Lword25

    /* Reading the result backwards yields the exact wire byte order.
     * Only an exact 20-byte match can set the result to Found. */
    ldi  r30, lo8(ducoTarget25)
    ldi  r31, hi8(ducoTarget25)
    clr  r29
.Lverify25:
    ld   r0, -X
    ld   r22, Z+
    cp   r0, r22
    brne .Lrev25
    cpi  r26, 2
    brne .Lverify25
    inc  r29

.Lrev25:
    dec  r28
    sbis _SFR_IO_ADDR(GPIOR0), 1
    rjmp .Lexit25
    mov  r30, r28
    rcall .Lload_slot25
    mov  r0, r22
    lsr  r0
    ror  r25
    ror  r24
    ror  r23
    ror  r22
    rcall .Lxor3_25
    sbis _SFR_IO_ADDR(GPIOR0), 1
    rjmp .Lexit25
    st   Z+, r22
    st   Z+, r23
    st   Z+, r24
    st   Z+, r25
    cpi  r28, 16
    brne .Lrev25

.Lexit25:
    mov  r24, r29
#if !defined(USIDR)
    pop  r29
    pop  r28
#endif
    ret

.Lptr_slot25:
    andi r30, 15
    lsl  r30
    lsl  r30
    clr  r31
    subi r30, lo8(-(ducoW))
    sbci r31, hi8(-(ducoW))
    ret

.Lload_slot25:
    rcall .Lptr_slot25
    ld   r22, Z+
    ld   r23, Z+
    ld   r24, Z+
    ld   r25, Z+
    ret

.Lxor3_25:
    mov  r30, r28
    subi r30, 3
    rcall .Lxor1_25
    mov  r30, r28
    subi r30, 8
    rcall .Lxor1_25
    mov  r30, r28
    subi r30, 14
    rcall .Lxor1_25
    mov  r30, r28
    rjmp .Lptr_slot25

.Lxor1_25:
    andi r30, 15
    lsl  r30
    lsl  r30
    clr  r31
    subi r30, lo8(-(ducoW))
    sbci r31, hi8(-(ducoW))
    ld   r0, Z+
    eor  r22, r0
    ld   r0, Z+
    eor  r23, r0
    ld   r0, Z+
    eor  r24, r0
    ld   r0, Z+
    eor  r25, r0
    ret
.size hydraCheckNonceAsm, .-hydraCheckNonceAsm

/* ============================================================================
 * PROFILE 45: ATtiny45 HIGH-SPEED ENGINE (<= 4 KB Flash / 135 B Global SRAM = 52.7%)
 * - Persistent incremental W[16..31] lives directly in ducoW[0..63] during Mining.
 * - Temporary 64-byte W[32..79] ring buffer is allocated on an ISR-safe stack frame
 *   inside hydraCheckNonceAsm (leaving ~29 B of untouched stack headroom even under ISR).
 * ============================================================================ */
#elif TINY_PROFILE == 45

.macro round45 mode, a, b, c, d, e
    ld   r0, Z+
    add  \e, r0
    ld   r0, Z+
    adc  \e+1, r0
    ld   r0, Z+
    adc  \e+2, r0
    ld   r0, Z+
    adc  \e+3, r0

    .if (\mode) == 0
        movw r22, \c
        movw r24, \c+2
        .irp i,0,1,2,3
            eor 22+\i, \d+\i
            and 22+\i, \b+\i
            eor 22+\i, \d+\i
        .endr
        subi r22, lo8(-0x5a827999)
        sbci r23, hi8(-0x5a827999)
        sbci r24, hlo8(-0x5a827999)
        sbci r25, hhi8(-0x5a827999)
    .elseif (\mode) == 1
        movw r22, \b
        movw r24, \b+2
        .irp i,0,1,2,3
            eor 22+\i, \c+\i
            eor 22+\i, \d+\i
        .endr
        add  r22, r26
        adc  r23, r27
        adc  r24, r28
        adc  r25, r29
    .else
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
    .endif

    add  \e,   r22
    adc  \e+1, r23
    adc  \e+2, r24
    adc  \e+3, r25

    movw r22, \a
    movw r24, \a+2
    mov  r0, r22
    .rept 3
        lsr r0
        ror r25
        ror r24
        ror r23
        ror r22
    .endr
    add  \e,   r25
    adc  \e+1, r22
    adc  \e+2, r23
    adc  \e+3, r24

    mov  r0, \b
    .rept 2
        lsr r0
        ror \b+3
        ror \b+2
        ror \b+1
        ror \b
    .endr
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
    ldi  r28, lo8(ducoTargetRev)
    ldi  r29, hi8(ducoTargetRev)
    ldi  r18, 5
.Lprep45_target:
    sbiw r26, 4
    ld   r19, X+
    lpm  r0, Z+
    sub  r19, r0
    ld   r20, X+
    lpm  r0, Z+
    sbc  r20, r0
    ld   r21, X+
    lpm  r0, Z+
    sbc  r21, r0
    ld   r2, X+
    lpm  r0, Z+
    sbc  r2, r0
    sbiw r26, 4

    cpi  r18, 5
    brne 2f
    ldi  r22, 2
7:  lsl  r19
    rol  r20
    rol  r21
    rol  r2
    adc  r19, r1
    dec  r22
    brne 7b
    sts  ducoReqA76 + 0, r19
    sts  ducoReqA76 + 1, r20
    sts  ducoReqA76 + 2, r21
    sts  ducoReqA76 + 3, r2
    rjmp 8f
2:  st   Y+, r19
    st   Y+, r20
    st   Y+, r21
    st   Y+, r2
8:  dec  r18
    brne .Lprep45_target

    ldi  r30, lo8(.Lsha1_iv_rev)
    ldi  r31, hi8(.Lsha1_iv_rev)
    ldi  r26, 2
    clr  r27
3:  lpm  r0, Z+
    st   X+, r0
    cpi  r26, 22
    brne 3b

    ldi  r30, lo8(ducoW)
    ldi  r31, hi8(ducoW)
    rcall .Ltwo_ch45
    rcall .Ltwo_ch45
    rcall .Ltwo_ch45
    rcall .Ltwo_ch45
    rcall .Ltwo_ch45

    ldi  r30, lo8(ducoState10)
    ldi  r31, hi8(ducoState10)
    ldi  r26, 2
    clr  r27
4:  ld   r0, X+
    st   Z+, r0
    cpi  r26, 22
    brne 4b

    ldi  r26, lo8(ducoW + 40)
    ldi  r27, hi8(ducoW + 40)
    ldi  r18, 24
5:  st   X+, r1
    dec  r18
    brne 5b

    ldi  r18, 0x80
    sts  ducoW + 42, r18
    ldi  r19, '0'
    sts  ducoW + 43, r19
    ldi  r20, 0x48
    sts  ducoW + 60, r20
    ldi  r21, 0x01
    sts  ducoW + 61, r21

    ldi  r26, lo8(ducoSufBE)
    ldi  r27, hi8(ducoSufBE)
    st   X+, r19
    st   X+, r18
    ldi  r22, 4
6:  st   X+, r1
    dec  r22
    brne 6b
    sts  ducoCurCand + 0, r1
    sts  ducoCurCand + 1, r1
    sts  ducoCurW15Lo, r20

    /* Expand initial W[16..31] directly in-place inside ducoW[0..63] */
    ldi  r28, lo8(ducoW)
    ldi  r29, hi8(ducoW)
    rcall .Lexpand16_buf

    pop  r29
    pop  r28
    ret
.size hydraPrepareJobAsm, .-hydraPrepareJobAsm

.global hydraCheckNonceAsm
.type hydraCheckNonceAsm,@function
hydraCheckNonceAsm:
    push r28
    push r29

    /* Allocate ISR-safe 64-byte scratch buffer on stack for W[10..15] / W[32..79] */
    cli
    in   r28, _SFR_IO_ADDR(SPL)
    in   r29, _SFR_IO_ADDR(SPH)
    subi r28, 64
    sbci r29, 0
    out  _SFR_IO_ADDR(SPH), r29
    out  _SFR_IO_ADDR(SPL), r28
    sei
    adiw r28, 1                 /* Y = &W_scratch[0] */

.Lcand_sync45:
    lds  r18, ducoCurCand + 0
    lds  r19, ducoCurCand + 1
    cp   r18, r24
    cpc  r19, r25
    breq .Lcand_ready45
    push r24
    push r25
    subi r18, lo8(-1)
    sbci r19, hi8(-1)
    sts  ducoCurCand + 0, r18
    sts  ducoCurCand + 1, r19
    rcall .Lstep_once45
    pop  r25
    pop  r24
    in   r28, _SFR_IO_ADDR(SPL)
    in   r29, _SFR_IO_ADDR(SPH)
    adiw r28, 1
    rjmp .Lcand_sync45

.Lcand_ready45:
    /* Materialize W[10..15] into W_scratch[40..63] (Y = &W_scratch[0]) */
    ldi  r30, lo8(ducoSufBE)
    ldi  r31, hi8(ducoSufBE)
    movw r26, r28
    adiw r26, 40
    ldd  r0, Z+3
    st   X+, r0
    ldd  r0, Z+2
    st   X+, r0
    ldd  r0, Z+1
    st   X+, r0
    ldd  r0, Z+0
    st   X+, r0
    st   X+, r1
    st   X+, r1
    ldd  r0, Z+5
    st   X+, r0
    ldd  r0, Z+4
    st   X+, r0
    ldi  r22, 12
2:  st   X+, r1
    dec  r22
    brne 2b
    lds  r0, ducoCurW15Lo
    st   X+, r0
    ldi  r22, 1
    st   X+, r22
    st   X+, r1
    st   X+, r1

    movw r30, r28
    adiw r30, 40                /* Z = &W_scratch[40] */
    ldi  r28, lo8(ducoState10)
    ldi  r29, hi8(ducoState10)
    ldi  r26, 2
    clr  r27
1:  ld   r0, Y+
    st   X+, r0
    cpi  r26, 22
    brne 1b

    /* Rounds 10..15 from W_scratch[40..63] */
    rcall .Ltwo_ch45
    rcall .Ltwo_ch45
    rcall .Ltwo_ch45

    /* Rounds 16..31 directly from persistent ducoW[0..63] (Base16_31) */
    ldi  r30, lo8(ducoW)
    ldi  r31, hi8(ducoW)
    rcall .Ltwo_ch45
    rcall .Ltwo_ch45

    sbis _SFR_IO_ADDR(GPIOR0), 1
    rjmp .Lmiss45
    rcall .Lload_k1_45
    rcall .Lfour_par45
    rcall .Lfour_par45
    rcall .Lfour_par45

    /* Copy ducoW (Base16_31) -> W_scratch[0..63] & expand W[32..47] */
    sbis _SFR_IO_ADDR(GPIOR0), 1
    rjmp .Lmiss45
    in   r26, _SFR_IO_ADDR(SPL)
    in   r27, _SFR_IO_ADDR(SPH)
    adiw r26, 1
    movw r28, r26               /* Y = &W_scratch[0] */
    ldi  r30, lo8(ducoW)
    ldi  r31, hi8(ducoW)
    ldi  r22, 16
3:  ld   r0, Z+
    st   X+, r0
    ld   r0, Z+
    st   X+, r0
    ld   r0, Z+
    st   X+, r0
    ld   r0, Z+
    st   X+, r0
    dec  r22
    brne 3b

    rcall .Lexpand16_buf
    rcall .Lload_k1_45
    rcall .Lfour_par45
    rcall .Lfour_par45
    rcall .Lfour_maj45
    rcall .Lfour_maj45

    sbis _SFR_IO_ADDR(GPIOR0), 1
    rjmp .Lmiss45
    in   r28, _SFR_IO_ADDR(SPL)
    in   r29, _SFR_IO_ADDR(SPH)
    adiw r28, 1
    rcall .Lexpand16_buf
    rcall .Lfour_maj45
    rcall .Lfour_maj45
    rcall .Lfour_maj45
    rcall .Lload_k3_45
    rcall .Lfour_par45

    sbis _SFR_IO_ADDR(GPIOR0), 1
    rjmp .Lmiss45
    in   r28, _SFR_IO_ADDR(SPL)
    in   r29, _SFR_IO_ADDR(SPH)
    adiw r28, 1
    rcall .Lexpand12_buf
    rcall .Lload_k3_45
    rcall .Lfour_par45
    rcall .Lfour_par45
    rcall .Lfour_par45

    ldi  r26, lo8(ducoReqA76)
    ldi  r27, hi8(ducoReqA76)
    ld   r0, X+
    cp   r18, r0
    ld   r0, X+
    cpc  r19, r0
    ld   r0, X+
    cpc  r20, r0
    ld   r0, X+
    cpc  r21, r0
    brne .Lmiss45

    /* Rare 1-in-2^32 A76 hit: finish W[76..79] in W_scratch[48..63] & check remaining 128 bits */
    in   r28, _SFR_IO_ADDR(SPL)
    in   r29, _SFR_IO_ADDR(SPH)
    adiw r28, 1
    movw r30, r28
    adiw r28, 36
    adiw r30, 16
    ldi  r26, 2
    ldi  r27, 3
    rcall .Lexp_reg2_loop

    in   r30, _SFR_IO_ADDR(SPL)
    in   r31, _SFR_IO_ADDR(SPH)
    adiw r30, 49                /* Z = &W_scratch[48] */
    rcall .Lload_k3_45
    rcall .Lfour_par45

    ldi  r26, lo8(ducoTargetRev)
    ldi  r27, hi8(ducoTargetRev)
    ldi  r30, 6
    clr  r31
5:  ld   r0, X+
    ld   r22, Z+
    cp   r0, r22
    brne .Lmiss45
    cpi  r30, 22
    brne 5b

    ldi  r24, 1
    rjmp .Lexit45
.Lmiss45:
    clr  r24
.Lexit45:
    cli
    in   r28, _SFR_IO_ADDR(SPL)
    in   r29, _SFR_IO_ADDR(SPH)
    subi r28, lo8(-64)
    sbci r29, hi8(-64)
    out  _SFR_IO_ADDR(SPH), r29
    out  _SFR_IO_ADDR(SPL), r28
    sei
    pop  r29
    pop  r28
    ret

.Lload_k1_45:
    ldi  r26, lo8(0x6ed9eba1)
    ldi  r27, hi8(0x6ed9eba1)
    ldi  r28, hlo8(0x6ed9eba1)
    ldi  r29, hhi8(0x6ed9eba1)
    ret

.Lload_k3_45:
    ldi  r26, lo8(0xca62c1d6)
    ldi  r27, hi8(0xca62c1d6)
    ldi  r28, hlo8(0xca62c1d6)
    ldi  r29, hhi8(0xca62c1d6)
    ret

/* Caller passes Y = &W_scratch[0] (used only on rare length-grow transition) */
.Lstep_once45:
    movw r14, r28               /* save &W_scratch[0] in r15:r14 */
    lds  r21, ducoCurW15Lo
    subi r21, 0x40
    lsr  r21
    lsr  r21
    lsr  r21
    mov  r20, r21
.Lcarry_loop45:
    dec  r20
    brmi .Llen_grow45
    ldi  r26, lo8(ducoSufBE)
    ldi  r27, hi8(ducoSufBE)
    add  r26, r20
    adc  r27, r1
    ld   r18, X
    cpi  r18, '9'
    breq .Lwrap_nine45
    mov  r22, r18
    inc  r18
    st   X, r18
    eor  r22, r18
    rjmp .Lpatch_base16_31_byte

.Lwrap_nine45:
    ldi  r18, '0'
    st   X, r18
    ldi  r22, ('9' ^ '0')
    push r20
    push r21
    rcall .Lpatch_base16_31_byte
    pop  r21
    pop  r20
    rjmp .Lcarry_loop45

.Llen_grow45:
    ldi  r18, '1'
    sts  ducoSufBE + 0, r18
    ldi  r26, lo8(ducoSufBE)
    ldi  r27, hi8(ducoSufBE)
    add  r26, r21
    adc  r27, r1
    ldi  r18, '0'
    st   X+, r18
    ldi  r18, 0x80
    st   X,  r18

    push r21
    clr  r20
    ldi  r22, ('0' ^ '1')
    rcall .Lpatch_base16_31_byte
    pop  r20
    push r20
    ldi  r22, (0x80 ^ '0')
    rcall .Lpatch_base16_31_byte
    pop  r20
    inc  r20
    ldi  r22, 0x80
    rcall .Lpatch_base16_31_byte

    lds  r18, ducoCurW15Lo
    mov  r19, r18
    subi r19, lo8(-8)
    sts  ducoCurW15Lo, r19
    eor  r18, r19

    movw r26, r14               /* X = &W_scratch[0] */
    ldi  r20, 64
1:  st   X+, r1
    dec  r20
    brne 1b
    sbiw r26, 4
    st   X, r18                 /* W_scratch[60] = dW15 */
    movw r28, r14               /* Y = &W_scratch[0] */
    rcall .Lexpand16_buf        /* returns Z = &W_scratch[0] */
    ldi  r26, lo8(ducoW)
    ldi  r27, hi8(ducoW)
    ldi  r20, 64
2:  ld   r0, Z+
    ld   r18, X
    eor  r18, r0
    st   X+, r18
    dec  r20
    brne 2b
    ret

/* Patches persistent Base16_31 inside ducoW[0..63] */
.Lpatch_base16_31_byte:
    clr  r23
    ldi  r24, 3
    cpi  r20, 4
    brlo 1f
    ldi  r23, 4
    ldi  r24, 7
1:  sub  r24, r20
    mov  r25, r24
    inc  r25
    andi r25, 3
    add  r24, r23
    add  r25, r23

    ldi  r30, lo8(ducoW)
    ldi  r31, hi8(ducoW)
    movw r28, r30
    add  r30, r24
    adc  r31, r1
    add  r28, r25
    adc  r29, r1

    mov  r18, r22
    clr  r19
    lsl  r18
    rol  r19
    ldd  r0, Z+8
    eor  r0, r18
    std  Z+8, r0
    ldd  r0, Y+8
    eor  r0, r19
    std  Y+8, r0

    movw r22, r18
    lsl  r22
    rol  r23
    ldd  r0, Z+20
    eor  r0, r22
    std  Z+20, r0
    ldd  r0, Y+20
    eor  r0, r23
    std  Y+20, r0
    ldd  r0, Z+52
    eor  r0, r22
    std  Z+52, r0
    ldd  r0, Y+52
    eor  r0, r23
    std  Y+52, r0

    movw r24, r18
    eor  r24, r22
    eor  r25, r23
    ldd  r0, Z+40
    eor  r0, r24
    std  Z+40, r0
    ldd  r0, Y+40
    eor  r0, r25
    std  Y+40, r0

    movw r24, r22
    lsl  r24
    rol  r25
    eor  r18, r24
    eor  r19, r25
    ldd  r0, Z+32
    eor  r0, r18
    std  Z+32, r0
    ldd  r0, Y+32
    eor  r0, r19
    std  Y+32, r0

    movw r18, r24
    lsl  r18
    rol  r19
    eor  r22, r18
    eor  r23, r19
    ldd  r0, Z+44
    eor  r0, r22
    std  Z+44, r0
    ldd  r0, Y+44
    eor  r0, r23
    std  Y+44, r0

    lsl  r18
    rol  r19
    eor  r24, r18
    eor  r25, r19
    ldd  r0, Z+56
    eor  r0, r24
    std  Z+56, r0
    ldd  r0, Y+56
    eor  r0, r25
    std  Y+56, r0
    ret

/* Expands 16 or 12 words in-place inside 64-byte buffer pointed to by Y (r28:r29);
 * returns Z = buffer base, preserving r2..r21 */
.Lexpand16_buf:
    ldi  r27, 3
    rjmp .Lexpand_run
.Lexpand12_buf:
    ldi  r27, 1
.Lexpand_run:
    push r27
    push r28
    push r29
    movw r30, r28
    adiw r30, 32
    ldi  r27, 3
    rcall .Lexpand8
    pop  r31
    pop  r30                    /* Z = buf_base */
    pop  r27
    push r30
    push r31
    movw r28, r30
    adiw r28, 32                /* Y = buf_base + 32 */
    rcall .Lexpand8
    pop  r31
    pop  r30                    /* Z = buf_base */
    ret

.Lexpand8:
    ldi  r26, 3
1:  ldd  r22, Y+0
    ldd  r23, Y+1
    ldd  r24, Y+2
    ldd  r25, Y+3
    ldd  r0,  Y+8
    eor  r22, r0
    ldd  r0,  Y+9
    eor  r23, r0
    ldd  r0,  Y+10
    eor  r24, r0
    ldd  r0,  Y+11
    eor  r25, r0
    ldd  r0,  Z+0
    eor  r22, r0
    ldd  r0,  Z+1
    eor  r23, r0
    ldd  r0,  Z+2
    eor  r24, r0
    ldd  r0,  Z+3
    eor  r25, r0
    ldd  r0,  Z+20
    eor  r22, r0
    ldd  r0,  Z+21
    eor  r23, r0
    ldd  r0,  Z+22
    eor  r24, r0
    ldd  r0,  Z+23
    eor  r25, r0
    lsl  r22
    rol  r23
    rol  r24
    rol  r25
    adc  r22, r1
    st   Y+,  r22
    st   Y+,  r23
    st   Y+,  r24
    st   Y+,  r25
    adiw r30, 4
    dec  r26
    brne 1b

    sbiw r28, 12
    mov  r26, r27
.Lexp_reg2_loop:
    ldd  r22, Y+12
    ldd  r23, Y+13
    ldd  r24, Y+14
    ldd  r25, Y+15
    ldd  r0,  Y+20
    eor  r22, r0
    ldd  r0,  Y+21
    eor  r23, r0
    ldd  r0,  Y+22
    eor  r24, r0
    ldd  r0,  Y+23
    eor  r25, r0
    ldd  r0,  Z+0
    eor  r22, r0
    ldd  r0,  Z+1
    eor  r23, r0
    ldd  r0,  Z+2
    eor  r24, r0
    ldd  r0,  Z+3
    eor  r25, r0
    ldd  r0,  Y+0
    eor  r22, r0
    ldd  r0,  Y+1
    eor  r23, r0
    ldd  r0,  Y+2
    eor  r24, r0
    ldd  r0,  Y+3
    eor  r25, r0
    lsl  r22
    rol  r23
    rol  r24
    rol  r25
    adc  r22, r1
    std  Y+12, r22
    std  Y+13, r23
    std  Y+14, r24
    std  Y+15, r25
    adiw r28, 4
    adiw r30, 4
    dec  r26
    brne .Lexp_reg2_loop

    cpi  r27, 1
    breq .Lexp_ret
    sbiw r30, 24
    ldi  r26, 2
3:  ldd  r22, Y+12
    ldd  r23, Y+13
    ldd  r24, Y+14
    ldd  r25, Y+15
    ldd  r0,  Z+0
    eor  r22, r0
    ldd  r0,  Z+1
    eor  r23, r0
    ldd  r0,  Z+2
    eor  r24, r0
    ldd  r0,  Z+3
    eor  r25, r0
    ldd  r0,  Z+24
    eor  r22, r0
    ldd  r0,  Z+25
    eor  r23, r0
    ldd  r0,  Z+26
    eor  r24, r0
    ldd  r0,  Z+27
    eor  r25, r0
    ldd  r0,  Y+0
    eor  r22, r0
    ldd  r0,  Y+1
    eor  r23, r0
    ldd  r0,  Y+2
    eor  r24, r0
    ldd  r0,  Y+3
    eor  r25, r0
    lsl  r22
    rol  r23
    rol  r24
    rol  r25
    adc  r22, r1
    std  Y+12, r22
    std  Y+13, r23
    std  Y+14, r24
    std  Y+15, r25
    adiw r28, 4
    adiw r30, 4
    dec  r26
    brne 3b
.Lexp_ret:
    ret

.Ltwo_ch45:
    round45 0, 18, 14, 10,  6,  2
    round45 0,  2, 18, 14, 10,  6
.Lrot_state_by2:
    movw r22, r18
    movw r24, r20
    movw r18, r6
    movw r20, r8
    movw r6,  r14
    movw r8,  r16
    movw r14, r2
    movw r16, r4
    movw r2,  r10
    movw r4,  r12
    movw r10, r22
    movw r12, r24
    ret

.Lfour_par45:
    round45 1, 18, 14, 10,  6,  2
    round45 1,  2, 18, 14, 10,  6
    round45 1,  6,  2, 18, 14, 10
    round45 1, 10,  6,  2, 18, 14
    rjmp .Lrot_state_by4

.Lfour_maj45:
    round45 2, 18, 14, 10,  6,  2
    round45 2,  2, 18, 14, 10,  6
    round45 2,  6,  2, 18, 14, 10
    round45 2, 10,  6,  2, 18, 14
.Lrot_state_by4:
    movw r22, r18
    movw r24, r20
    movw r18, r14
    movw r20, r16
    movw r14, r10
    movw r16, r12
    movw r10, r6
    movw r12, r8
    movw r6,  r2
    movw r8,  r4
    movw r2,  r22
    movw r4,  r24
    ret
.size hydraCheckNonceAsm, .-hydraCheckNonceAsm

/* ============================================================================
 * PROFILE 85: ATtiny85 MAX-THROUGHPUT ENGINE (<= 8 KB Flash / <= 380 B SRAM)
 * - Global SRAM trimmed to 380 B (74% <= 75%), avoiding Arduino IDE's low-memory
 *   warning by keeping W[10..11] & W[15] live in ducoW[40..63] and expanding
 *   W[76..79] onto an ISR-safe 16B stack frame on rare 32-bit A76 matches.
 * - Straight-line 5-cycle `ldd/eor/std` GF(2) patchers for deltas 0x01, 0x03,
 *   and 0x07 + 2x-unrolled lane-grouped 0x08 table covering 0x0F (0x07^0x08) and
 *   single-carry steps ('9'->'0' = 0x01^0x08), updating 99% of nonces in place.
 * ============================================================================ */
#else

.macro ror2_85 w
    mov r0, \w
    .rept 2
        lsr r0
        ror \w+3
        ror \w+2
        ror \w+1
        ror \w
    .endr
.endm

.macro rot_a_add_e85 a, e
    ror2_85 \a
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

.macro load_w_add85 e
    ld   r0, Z+
    add  \e, r0
    ld   r0, Z+
    adc  \e+1, r0
    ld   r0, Z+
    adc  \e+2, r0
    ld   r0, Z+
    adc  \e+3, r0
.endm

.macro ch_add85 b, c, d, accum, add_k0=1
    movw r22, \c
    movw r24, \c+2
    .irp i,0,1,2,3
        eor 22+\i, \d+\i
        and 22+\i, \b+\i
        eor 22+\i, \d+\i
    .endr
    .if \add_k0
        subi r22, lo8(-0x5a827999)
        sbci r23, hi8(-0x5a827999)
        sbci r24, hlo8(-0x5a827999)
        sbci r25, hhi8(-0x5a827999)
    .endif
    add  \accum,   r22
    adc  \accum+1, r23
    adc  \accum+2, r24
    adc  \accum+3, r25
.endm

.macro par_rk_add85 b, c, d, accum
    movw r22, \b
    movw r24, \b+2
    .irp i,0,1,2,3
        eor 22+\i, \c+\i
        eor 22+\i, \d+\i
    .endr
    add  r22, r26
    adc  r23, r27
    adc  r24, r28
    adc  r25, r29
    add  \accum,   r22
    adc  \accum+1, r23
    adc  \accum+2, r24
    adc  \accum+3, r25
.endm

.macro maj_k2_add85 b, c, d, accum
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

.macro par_step85 a, b, c, d, e
    load_w_add85 \e
    par_rk_add85 \a, \b, \c, \d
    rot_a_add_e85 \a, \e
.endm

.macro maj_step85 a, b, c, d, e
    load_w_add85 \e
    maj_k2_add85 \a, \b, \c, \d
    rot_a_add_e85 \a, \e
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
    ldi  r18, 5
.Lprep85_tloop:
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
7:  mov  r0, r25
    lsl  r0
    rol  r22
    rol  r23
    rol  r24
    rol  r25
    dec  r19
    brne 7b
    ldi  r28, lo8(ducoReqA76)
    ldi  r29, hi8(ducoReqA76)
    rjmp 6f
2:  cpi  r18, 4
    brne 3f
    ldi  r28, lo8(ducoTarget85 + 8)
    ldi  r29, hi8(ducoTarget85 + 8)
    rjmp 6f
3:  cpi  r18, 3
    brne 4f
    ldi  r28, lo8(ducoTarget85 + 4)
    ldi  r29, hi8(ducoTarget85 + 4)
    rjmp 6f
4:  cpi  r18, 2
    brne 5f
    ror2_85 22
    ldi  r28, lo8(ducoTarget85 + 0)
    ldi  r29, hi8(ducoTarget85 + 0)
    rjmp 6f
5:  ldi  r28, lo8(ducoTarget85 + 12)
    ldi  r29, hi8(ducoTarget85 + 12)
6:  st   Y+, r22
    st   Y+, r23
    st   Y+, r24
    st   Y+, r25
    dec  r18
    breq 8f
    rjmp .Lprep85_tloop
8:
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
.Lprep85_r0_9:
    load_w_add85 2
    ch_add85 14, 10, 6, 2, 1
    movw r22, 18
    movw r24, 20
    ror2_85 22
    lsr  r0
    ror  r25
    ror  r24
    ror  r23
    ror  r22
    add  r2, r25
    adc  r3, r22
    adc  r4, r23
    adc  r5, r24
    ror2_85 14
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
    rjmp .Lprep85_r0_9
2:
    ch_add85 14, 10, 6, 2, 1
    ror2_85 14
    ch_add85 18, 14, 10, 6, 1
    rot_a_add_e85 18, 2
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
    ldi  r18, 0x48
    sts  ducoW + 60, r18
    ldi  r18, 0x01
    sts  ducoW + 61, r18
    sts  ducoCurCand + 0, r1
    sts  ducoCurCand + 1, r1

    rcall .Lexpand60_ducow

    pop  r29
    pop  r28
    ret
.size hydraPrepareJobAsm, .-hydraPrepareJobAsm

.global hydraCheckNonceAsm
.type hydraCheckNonceAsm,@function
hydraCheckNonceAsm:
    push r28
    push r29

.Lcand_sync85:
    lds  r18, ducoCurCand + 0
    lds  r19, ducoCurCand + 1
    cp   r18, r24
    cpc  r19, r25
    breq .Lcand_ready85
    push r24
    push r25
    subi r18, lo8(-1)
    sbci r19, hi8(-1)
    sts  ducoCurCand + 0, r18
    sts  ducoCurCand + 1, r19
    rcall .Lstep_once85
    pop  r25
    pop  r24
    rjmp .Lcand_sync85

.Lcand_ready85:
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

    ch_add85 18, 2, 6, 10, 0
    rot_a_add_e85 18, 14

    ch_add85 14, 18, 2, 6, 1
    rot_a_add_e85 14, 10

    ch_add85 10, 14, 18, 2, 1
    rot_a_add_e85 10, 6

    ch_add85 6, 10, 14, 18, 1
    rot_a_add_e85 6, 2

    lds  r0, ducoW + 60
    add  r18, r0
    ldi  r22, 1
    adc  r19, r22
    adc  r20, r1
    adc  r21, r1
    ch_add85 2, 6, 10, 14, 1
    rot_a_add_e85 2, 18

    ldi  r30, lo8(ducoW + 64)
    ldi  r31, hi8(ducoW + 64)

    load_w_add85 14
    ch_add85 18, 2, 6, 10, 1
    rot_a_add_e85 18, 14

    load_w_add85 10
    ch_add85 14, 18, 2, 6, 1
    rot_a_add_e85 14, 10

    load_w_add85 6
    ch_add85 10, 14, 18, 2, 1
    rot_a_add_e85 10, 6

    load_w_add85 2
    rcall .Lload_k1_85
    par_rk_add85 6, 10, 14, 18
    rot_a_add_e85 6, 2

    sbis _SFR_IO_ADDR(GPIOR0), 1
    rjmp .Lmiss85
    clt
    rcall .Lten_par85
    set
    rcall .Lten_par85

    sbis _SFR_IO_ADDR(GPIOR0), 1
    rjmp .Lmiss85
    clt
    rcall .Lten_maj85
    set
    rcall .Lten_maj85

    sbis _SFR_IO_ADDR(GPIOR0), 1
    rjmp .Lmiss85
    clt
    rcall .Lten_par85
    rcall .Lfive_par85

    load_w_add85 18
    par_rk_add85 2, 6, 10, 14
    rot_a_add_e85 2, 18

    lds  r0, ducoReqA76 + 0
    cp   r18, r0
    brne .Lmiss85_fast
    lds  r0, ducoReqA76 + 1
    cpc  r19, r0
    lds  r0, ducoReqA76 + 2
    cpc  r20, r0
    lds  r0, ducoReqA76 + 3
    cpc  r21, r0
    breq .La76_hit85
.Lmiss85_fast:
    clr  r24
    pop  r29
    pop  r28
    ret

.La76_hit85:
    cli
    in   r26, _SFR_IO_ADDR(SPL)
    in   r27, _SFR_IO_ADDR(SPH)
    sbiw r26, 16
    out  _SFR_IO_ADDR(SPH), r27
    out  _SFR_IO_ADDR(SPL), r26
    sei
    adiw r26, 1

    ldi  r30, lo8(ducoW + 240)
    ldi  r31, hi8(ducoW + 240)
    ldi  r28, 4
1:  rcall .Lexpand_one_word85
    cpi  r28, 4
    brne 2f
    sts  ducoW + 304, r22
    sts  ducoW + 305, r23
    sts  ducoW + 306, r24
    sts  ducoW + 307, r25
2:  st   X+, r22
    st   X+, r23
    st   X+, r24
    st   X+, r25
    dec  r28
    brne 1b

    sbiw r26, 16
    movw r30, r26
    rcall .Lload_k3_85
    clt
    rcall .Lfour_tail_par85

    sbiw r30, 1
    cli
    out  _SFR_IO_ADDR(SPH), r31
    out  _SFR_IO_ADDR(SPL), r30
    sei

    ldi  r26, lo8(ducoTarget85)
    ldi  r27, hi8(ducoTarget85)
    ldi  r30, 6
    clr  r31
3:  ld   r0, X+
    ld   r22, Z+
    cp   r0, r22
    brne .Lmiss85
    cpi  r30, 18
    brne 3b
    ldi  r30, 2
4:  ld   r0, X+
    ld   r22, Z+
    cp   r0, r22
    brne .Lmiss85
    cpi  r30, 6
    brne 4b

    ldi  r24, 1
    rjmp .Lexit85
.Lmiss85:
    clr  r24
.Lexit85:
    pop  r29
    pop  r28
    ret

.Lload_k1_85:
    ldi  r26, lo8(0x6ed9eba1)
    ldi  r27, hi8(0x6ed9eba1)
    ldi  r28, hlo8(0x6ed9eba1)
    ldi  r29, hhi8(0x6ed9eba1)
    ret

.Lload_k3_85:
    ldi  r26, lo8(0xca62c1d6)
    ldi  r27, hi8(0xca62c1d6)
    ldi  r28, hlo8(0xca62c1d6)
    ldi  r29, hhi8(0xca62c1d6)
    ret

.Lten_par85:
    par_step85  2,  6, 10, 14, 18
    par_step85 18,  2,  6, 10, 14
    par_step85 14, 18,  2,  6, 10
    par_step85 10, 14, 18,  2,  6
    par_step85  6, 10, 14, 18,  2
.Lfive_par85:
    par_step85  2,  6, 10, 14, 18
.Lfour_tail_par85:
    par_step85 18,  2,  6, 10, 14
    par_step85 14, 18,  2,  6, 10
    par_step85 10, 14, 18,  2,  6
    load_w_add85 2
    brts .Lpar85_to_maj39
    par_rk_add85 6, 10, 14, 18
.Lpar85_end:
    rot_a_add_e85 6, 2
    ret
.Lpar85_to_maj39:
    maj_k2_add85 6, 10, 14, 18
    rjmp .Lpar85_end

.Lten_maj85:
    maj_step85  2,  6, 10, 14, 18
    maj_step85 18,  2,  6, 10, 14
    maj_step85 14, 18,  2,  6, 10
    maj_step85 10, 14, 18,  2,  6
    maj_step85  6, 10, 14, 18,  2
    maj_step85  2,  6, 10, 14, 18
    maj_step85 18,  2,  6, 10, 14
    maj_step85 14, 18,  2,  6, 10
    maj_step85 10, 14, 18,  2,  6
    load_w_add85 2
    brts .Lmaj85_to_par59
    maj_k2_add85 6, 10, 14, 18
.Lmaj85_end:
    rot_a_add_e85 6, 2
    ret
.Lmaj85_to_par59:
    rcall .Lload_k3_85
    par_rk_add85 6, 10, 14, 18
    rjmp .Lmaj85_end

.Lexpand60_ducow:
    ldi  r30, lo8(ducoW)
    ldi  r31, hi8(ducoW)
    ldi  r27, 60
.Lexpand_z_loop:
    rcall .Lexpand_one_word85
    std  Z+60, r22
    std  Z+61, r23
    std  Z+62, r24
    std  Z+63, r25
    dec  r27
    brne .Lexpand_z_loop
    ret

.Lexpand_one_word85:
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
    ret

.Lptr_suf_lane85:
    mov  r26, r20
    subi r26, lo8(-40)
    ldi  r27, 3
    eor  r26, r27
    clr  r27
    subi r26, lo8(-(ducoW))
    sbci r27, hi8(-(ducoW))
    ret

.Lsetup_patch_base85:
    cpi  r20, 4
    breq 1f
    ldi  r18, 3
    sub  r18, r20
    mov  r13, r18
    ldi  r18, lo8(ducoW + 64)
    ldi  r19, hi8(ducoW + 64)
    movw r14, r18
    ret
1:  ldi  r18, 3
    mov  r13, r18
    ldi  r18, lo8(ducoW + 68)
    ldi  r19, hi8(ducoW + 68)
    movw r14, r18
    ret

.Lstep_once85:
    lds  r21, ducoW + 60
    subi r21, 0x40
    lsr  r21
    lsr  r21
    lsr  r21
    mov  r20, r21
    dec  r20

    rcall .Lptr_suf_lane85
    ld   r18, X
    cpi  r18, '9'
    breq .Lcarry_entry85

    mov  r22, r18
    inc  r18
    st   X, r18
    eor  r22, r18

.Ldispatch_patch85:
    rcall .Lsetup_patch_base85
    cpi  r22, 0x01
    brne 1f
    rjmp .Lpatch_01
1:  cpi  r22, 0x03
    brne 2f
    rjmp .Lpatch_03
2:  cpi  r22, 0x07
    brne 3f
    rjmp .Lpatch_07
3:  rcall .Lpatch_07
    rjmp .Lpatch_08_tab

.Lcarry_entry85:
    ldi  r18, '0'
    st   X, r18
    tst  r20
    breq .Lgrow_len85

    dec  r20
    rcall .Lptr_suf_lane85
    ld   r18, X
    cpi  r18, '9'
    breq .Lmulti_carry_loop85

    mov  r22, r18
    inc  r18
    st   X, r18
    eor  r22, r18
    push r20
    push r22

    inc  r20
    rcall .Lsetup_patch_base85
    rcall .Lpatch_01
    rcall .Lpatch_08_tab

    pop  r22
    pop  r20
    rjmp .Ldispatch_patch85

.Lmulti_carry_loop85:
    ldi  r18, '0'
    st   X, r18
    dec  r20
    brmi .Lgrow_len85
    rcall .Lptr_suf_lane85
    ld   r18, X
    cpi  r18, '9'
    breq .Lmulti_carry_loop85
    inc  r18
    st   X, r18
    rjmp .Lexpand60_ducow

.Lgrow_len85:
    ldi  r18, '1'
    sts  ducoW + 43, r18
    mov  r20, r21
    rcall .Lptr_suf_lane85
    ldi  r18, '0'
    st   X, r18
    inc  r20
    rcall .Lptr_suf_lane85
    ldi  r18, 0x80
    st   X, r18
    lds  r18, ducoW + 60
    subi r18, lo8(-8)
    sts  ducoW + 60, r18
    rjmp .Lexpand60_ducow

.Lpatch_08_tab:
    ldi  r30, lo8(.Ltab_08)
    ldi  r31, hi8(.Ltab_08)
    clr  r25
1:  movw r26, r14
    mov  r22, r13
    add  r22, r25
    andi r22, 3
    add  r26, r22
    adc  r27, r1
    lpm  r24, Z+
    lsr  r24
    brcc 2f
    lpm  r22, Z+
    add  r26, r22
    adc  r27, r1
    lpm  r0,  Z+
    ld   r23, X
    eor  r23, r0
    st   X,   r23
    tst  r24
    breq 3f
2:  lpm  r22, Z+
    add  r26, r22
    adc  r27, r1
    lpm  r0,  Z+
    ld   r23, X
    eor  r23, r0
    st   X,   r23
    lpm  r22, Z+
    add  r26, r22
    adc  r27, r1
    lpm  r0,  Z+
    ld   r23, X
    eor  r23, r0
    st   X,   r23
    dec  r24
    brne 2b
3:  inc  r25
    cpi  r25, 3
    brlo 1b
    ret

.Ltab_08:
    .byte 0x21, 0x08, 0x10, 0x0c, 0x20, 0x0c, 0x50, 0x08, 0x30, 0x04, 0xa0, 0x08, 0x20, 0x04, 0x40, 0x08
    .byte 0xc0, 0x04, 0x80, 0x04, 0x40, 0x04, 0x80, 0x08, 0x80, 0x04, 0x20, 0x08, 0x40, 0x08, 0xe0, 0x04
    .byte 0x80, 0x04, 0x80, 0x04, 0x80, 0x04, 0x40, 0x08, 0x80, 0x04, 0x80, 0x04, 0x40, 0x08, 0x40, 0x04
    .byte 0x80, 0x04, 0x40, 0x04, 0x80, 0x04, 0x40, 0x04, 0x80, 0x04, 0x40, 0x04, 0x80, 0x08, 0x80, 0x14
    .byte 0x80, 0x20, 0x80, 0x25, 0x38, 0x01, 0x0c, 0x02, 0x0c, 0x05, 0x08, 0x03, 0x04, 0x0a, 0x08, 0x02
    .byte 0x04, 0x14, 0x08, 0x0c, 0x04, 0x28, 0x04, 0x04, 0x04, 0x08, 0x04, 0x50, 0x04, 0x08, 0x04, 0x33
    .byte 0x04, 0xa0, 0x04, 0x04, 0x04, 0x22, 0x04, 0x4e, 0x04, 0x08, 0x04, 0xcd, 0x04, 0x88, 0x04, 0x47
    .byte 0x04, 0x8a, 0x04, 0x08, 0x04, 0x8a, 0x04, 0x20, 0x08, 0x48, 0x08, 0xe0, 0x04, 0x80, 0x04, 0x84
    .byte 0x04, 0x80, 0x04, 0x46, 0x04, 0x08, 0x04, 0x84, 0x04, 0x88, 0x04, 0x4f, 0x04, 0x08, 0x0f, 0x98
    .byte 0x01, 0x0c, 0x02, 0x0c, 0x05, 0x08, 0x03, 0x04, 0x0a, 0x08, 0x02, 0x04, 0x14, 0x08, 0x0c, 0x04
    .byte 0x28, 0x04, 0x04, 0x04, 0x08, 0x04, 0x50, 0x04, 0x08, 0x04, 0x33, 0x04, 0xa0
    .balign 2

.Lpatch_01:
    ldi  r16, 0x10
    ldi  r17, 0x01
    ldi  r18, 0x50
    ldi  r19, 0x40
    ldi  r20, 0x02
    ldi  r21, 0x04
    ldi  r22, 0x0a
    ldi  r23, 0x06
    ldi  r24, 0x14
    ldi  r25, 0x08
    ldi  r26, 0x88
    ldi  r27, 0x11
    ldi  r30, 0x64
    movw r28, r14
    mov  r31, r13
    andi r31, 3
    add  r28, r31
    adc  r29, r1
    ldd  r0, Y+8
    eor  r0, r20
    std  Y+8, r0
    ldd  r0, Y+20
    eor  r0, r21
    std  Y+20, r0
    ldd  r0, Y+32
    eor  r0, r22
    std  Y+32, r0
    ldd  r0, Y+40
    eor  r0, r23
    std  Y+40, r0
    ldd  r0, Y+44
    eor  r0, r24
    std  Y+44, r0
    ldd  r0, Y+52
    eor  r0, r21
    std  Y+52, r0
    ldi  r31, 0x28
    ldd  r0, Y+56
    eor  r0, r31
    std  Y+56, r0
    subi r28, lo8(-64)
    sbci r29, hi8(-64)
    ldi  r31, 0x18
    ldd  r0, Y+0
    eor  r0, r31
    std  Y+0, r0
    ldd  r0, Y+4
    eor  r0, r18
    std  Y+4, r0
    ldd  r0, Y+8
    eor  r0, r25
    std  Y+8, r0
    ldd  r0, Y+12
    eor  r0, r16
    std  Y+12, r0
    ldi  r31, 0xa0
    ldd  r0, Y+16
    eor  r0, r31
    std  Y+16, r0
    ldd  r0, Y+20
    eor  r0, r16
    std  Y+20, r0
    ldd  r0, Y+24
    eor  r0, r30
    std  Y+24, r0
    ldd  r0, Y+28
    eor  r0, r19
    std  Y+28, r0
    ldd  r0, Y+32
    eor  r0, r25
    std  Y+32, r0
    ldd  r0, Y+36
    eor  r0, r19
    std  Y+36, r0
    ldi  r31, 0x9c
    ldd  r0, Y+40
    eor  r0, r31
    std  Y+40, r0
    ldd  r0, Y+44
    eor  r0, r16
    std  Y+44, r0
    ldi  r31, 0x90
    ldd  r0, Y+48
    eor  r0, r31
    std  Y+48, r0
    ldd  r0, Y+52
    eor  r0, r16
    std  Y+52, r0
    ldd  r0, Y+56
    eor  r0, r26
    std  Y+56, r0
    subi r28, lo8(-64)
    sbci r29, hi8(-64)
    ldd  r0, Y+0
    eor  r0, r16
    std  Y+0, r0
    ldd  r0, Y+4
    eor  r0, r16
    std  Y+4, r0
    ldi  r31, 0x68
    ldd  r0, Y+8
    eor  r0, r31
    std  Y+8, r0
    ldd  r0, Y+16
    eor  r0, r26
    std  Y+16, r0
    ldd  r0, Y+20
    eor  r0, r18
    std  Y+20, r0
    ldi  r31, 0xc8
    ldd  r0, Y+24
    eor  r0, r31
    std  Y+24, r0
    ldd  r0, Y+28
    eor  r0, r16
    std  Y+28, r0
    ldi  r31, 0xa8
    ldd  r0, Y+32
    eor  r0, r31
    std  Y+32, r0
    ldd  r0, Y+36
    eor  r0, r16
    std  Y+36, r0
    ldi  r31, 0xe8
    ldd  r0, Y+40
    eor  r0, r31
    std  Y+40, r0
    ldd  r0, Y+44
    eor  r0, r18
    std  Y+44, r0
    ldd  r0, Y+52
    eor  r0, r18
    std  Y+52, r0
    subi r28, lo8(-64)
    sbci r29, hi8(-64)
    ldd  r0, Y+8
    eor  r0, r16
    std  Y+8, r0
    ldi  r31, 0x80
    ldd  r0, Y+16
    eor  r0, r31
    std  Y+16, r0
    ldi  r31, 0xc0
    ldd  r0, Y+24
    eor  r0, r31
    std  Y+24, r0
    ldi  r31, 0x80
    ldd  r0, Y+32
    eor  r0, r31
    std  Y+32, r0
    ldi  r31, 0xf0
    ldd  r0, Y+40
    eor  r0, r31
    std  Y+40, r0
    movw r28, r14
    mov  r31, r13
    subi r31, lo8(-1)
    andi r31, 3
    add  r28, r31
    adc  r29, r1
    subi r28, lo8(-64)
    sbci r29, hi8(-64)
    ldd  r0, Y+28
    eor  r0, r17
    std  Y+28, r0
    ldd  r0, Y+40
    eor  r0, r20
    std  Y+40, r0
    ldd  r0, Y+48
    eor  r0, r17
    std  Y+48, r0
    ldi  r31, 0x05
    ldd  r0, Y+52
    eor  r0, r31
    std  Y+52, r0
    ldd  r0, Y+60
    eor  r0, r17
    std  Y+60, r0
    subi r28, lo8(-64)
    sbci r29, hi8(-64)
    ldd  r0, Y+0
    eor  r0, r22
    std  Y+0, r0
    ldd  r0, Y+4
    eor  r0, r17
    std  Y+4, r0
    ldd  r0, Y+8
    eor  r0, r23
    std  Y+8, r0
    ldd  r0, Y+12
    eor  r0, r24
    std  Y+12, r0
    ldd  r0, Y+20
    eor  r0, r21
    std  Y+20, r0
    ldi  r31, 0x29
    ldd  r0, Y+24
    eor  r0, r31
    std  Y+24, r0
    ldd  r0, Y+28
    eor  r0, r17
    std  Y+28, r0
    ldi  r31, 0x19
    ldd  r0, Y+32
    eor  r0, r31
    std  Y+32, r0
    ldi  r31, 0x51
    ldd  r0, Y+36
    eor  r0, r31
    std  Y+36, r0
    ldd  r0, Y+40
    eor  r0, r25
    std  Y+40, r0
    ldd  r0, Y+44
    eor  r0, r27
    std  Y+44, r0
    ldi  r31, 0xa1
    ldd  r0, Y+48
    eor  r0, r31
    std  Y+48, r0
    ldd  r0, Y+52
    eor  r0, r27
    std  Y+52, r0
    ldd  r0, Y+56
    eor  r0, r30
    std  Y+56, r0
    ldd  r0, Y+60
    eor  r0, r19
    std  Y+60, r0
    subi r28, lo8(-64)
    sbci r29, hi8(-64)
    ldi  r31, 0x09
    ldd  r0, Y+0
    eor  r0, r31
    std  Y+0, r0
    ldd  r0, Y+4
    eor  r0, r19
    std  Y+4, r0
    ldi  r31, 0x9c
    ldd  r0, Y+8
    eor  r0, r31
    std  Y+8, r0
    ldd  r0, Y+12
    eor  r0, r16
    std  Y+12, r0
    ldi  r31, 0x90
    ldd  r0, Y+16
    eor  r0, r31
    std  Y+16, r0
    ldd  r0, Y+20
    eor  r0, r16
    std  Y+20, r0
    ldd  r0, Y+24
    eor  r0, r26
    std  Y+24, r0
    ldd  r0, Y+28
    eor  r0, r17
    std  Y+28, r0
    ldd  r0, Y+32
    eor  r0, r16
    std  Y+32, r0
    ldd  r0, Y+36
    eor  r0, r27
    std  Y+36, r0
    ldi  r31, 0x69
    ldd  r0, Y+40
    eor  r0, r31
    std  Y+40, r0
    ldd  r0, Y+44
    eor  r0, r17
    std  Y+44, r0
    movw r28, r14
    mov  r31, r13
    subi r31, lo8(-2)
    andi r31, 3
    add  r28, r31
    adc  r29, r1
    subi r28, lo8(-64)
    sbci r29, hi8(-64)
    subi r28, lo8(-64)
    sbci r29, hi8(-64)
    ldd  r0, Y+60
    eor  r0, r17
    std  Y+60, r0
    subi r28, lo8(-64)
    sbci r29, hi8(-64)
    ldd  r0, Y+8
    eor  r0, r20
    std  Y+8, r0
    ldd  r0, Y+16
    eor  r0, r17
    std  Y+16, r0
    ldi  r31, 0x05
    ldd  r0, Y+20
    eor  r0, r31
    std  Y+20, r0
    ldd  r0, Y+28
    eor  r0, r17
    std  Y+28, r0
    ldd  r0, Y+32
    eor  r0, r22
    std  Y+32, r0
    ldd  r0, Y+36
    eor  r0, r17
    std  Y+36, r0
    ldd  r0, Y+40
    eor  r0, r23
    std  Y+40, r0
    ldd  r0, Y+44
    eor  r0, r24
    std  Y+44, r0
    ret

.Lpatch_03:
    ldi  r16, 0x30
    ldi  r17, 0x03
    ldi  r18, 0x01
    ldi  r19, 0xf0
    ldi  r20, 0xc0
    ldi  r21, 0x0c
    ldi  r22, 0x1e
    ldi  r23, 0x0a
    ldi  r24, 0x3c
    ldi  r25, 0x33
    ldi  r26, 0x18
    ldi  r27, 0xac
    ldi  r30, 0xa4
    movw r28, r14
    mov  r31, r13
    andi r31, 3
    add  r28, r31
    adc  r29, r1
    ldi  r31, 0x06
    ldd  r0, Y+8
    eor  r0, r31
    std  Y+8, r0
    ldd  r0, Y+20
    eor  r0, r21
    std  Y+20, r0
    ldd  r0, Y+32
    eor  r0, r22
    std  Y+32, r0
    ldd  r0, Y+40
    eor  r0, r23
    std  Y+40, r0
    ldd  r0, Y+44
    eor  r0, r24
    std  Y+44, r0
    ldd  r0, Y+52
    eor  r0, r21
    std  Y+52, r0
    ldi  r31, 0x78
    ldd  r0, Y+56
    eor  r0, r31
    std  Y+56, r0
    subi r28, lo8(-64)
    sbci r29, hi8(-64)
    ldi  r31, 0x28
    ldd  r0, Y+0
    eor  r0, r31
    std  Y+0, r0
    ldd  r0, Y+4
    eor  r0, r19
    std  Y+4, r0
    ldd  r0, Y+8
    eor  r0, r26
    std  Y+8, r0
    ldd  r0, Y+12
    eor  r0, r16
    std  Y+12, r0
    ldi  r31, 0xe0
    ldd  r0, Y+16
    eor  r0, r31
    std  Y+16, r0
    ldd  r0, Y+20
    eor  r0, r16
    std  Y+20, r0
    ldd  r0, Y+24
    eor  r0, r27
    std  Y+24, r0
    ldd  r0, Y+28
    eor  r0, r20
    std  Y+28, r0
    ldd  r0, Y+32
    eor  r0, r26
    std  Y+32, r0
    ldd  r0, Y+36
    eor  r0, r20
    std  Y+36, r0
    ldd  r0, Y+40
    eor  r0, r30
    std  Y+40, r0
    ldd  r0, Y+44
    eor  r0, r16
    std  Y+44, r0
    ldi  r31, 0xb0
    ldd  r0, Y+48
    eor  r0, r31
    std  Y+48, r0
    ldd  r0, Y+52
    eor  r0, r16
    std  Y+52, r0
    ldi  r31, 0x98
    ldd  r0, Y+56
    eor  r0, r31
    std  Y+56, r0
    subi r28, lo8(-64)
    sbci r29, hi8(-64)
    ldd  r0, Y+0
    eor  r0, r16
    std  Y+0, r0
    ldd  r0, Y+4
    eor  r0, r16
    std  Y+4, r0
    ldi  r31, 0xb8
    ldd  r0, Y+8
    eor  r0, r31
    std  Y+8, r0
    ldi  r31, 0x98
    ldd  r0, Y+16
    eor  r0, r31
    std  Y+16, r0
    ldd  r0, Y+20
    eor  r0, r19
    std  Y+20, r0
    ldi  r31, 0x58
    ldd  r0, Y+24
    eor  r0, r31
    std  Y+24, r0
    ldd  r0, Y+28
    eor  r0, r16
    std  Y+28, r0
    ldi  r31, 0xf8
    ldd  r0, Y+32
    eor  r0, r31
    std  Y+32, r0
    ldd  r0, Y+36
    eor  r0, r16
    std  Y+36, r0
    ldi  r31, 0x38
    ldd  r0, Y+40
    eor  r0, r31
    std  Y+40, r0
    ldd  r0, Y+44
    eor  r0, r19
    std  Y+44, r0
    ldd  r0, Y+52
    eor  r0, r19
    std  Y+52, r0
    subi r28, lo8(-64)
    sbci r29, hi8(-64)
    ldd  r0, Y+8
    eor  r0, r16
    std  Y+8, r0
    ldi  r31, 0x80
    ldd  r0, Y+16
    eor  r0, r31
    std  Y+16, r0
    ldi  r31, 0x40
    ldd  r0, Y+24
    eor  r0, r31
    std  Y+24, r0
    ldi  r31, 0x80
    ldd  r0, Y+32
    eor  r0, r31
    std  Y+32, r0
    ldi  r31, 0x10
    ldd  r0, Y+40
    eor  r0, r31
    std  Y+40, r0
    movw r28, r14
    mov  r31, r13
    subi r31, lo8(-1)
    andi r31, 3
    add  r28, r31
    adc  r29, r1
    subi r28, lo8(-64)
    sbci r29, hi8(-64)
    ldd  r0, Y+16
    eor  r0, r18
    std  Y+16, r0
    ldd  r0, Y+28
    eor  r0, r17
    std  Y+28, r0
    ldi  r31, 0x07
    ldd  r0, Y+40
    eor  r0, r31
    std  Y+40, r0
    ldi  r31, 0x02
    ldd  r0, Y+48
    eor  r0, r31
    std  Y+48, r0
    ldi  r31, 0x0f
    ldd  r0, Y+52
    eor  r0, r31
    std  Y+52, r0
    ldd  r0, Y+56
    eor  r0, r18
    std  Y+56, r0
    ldd  r0, Y+60
    eor  r0, r17
    std  Y+60, r0
    subi r28, lo8(-64)
    sbci r29, hi8(-64)
    ldd  r0, Y+0
    eor  r0, r22
    std  Y+0, r0
    ldd  r0, Y+4
    eor  r0, r17
    std  Y+4, r0
    ldd  r0, Y+8
    eor  r0, r23
    std  Y+8, r0
    ldd  r0, Y+12
    eor  r0, r24
    std  Y+12, r0
    ldd  r0, Y+16
    eor  r0, r18
    std  Y+16, r0
    ldd  r0, Y+20
    eor  r0, r21
    std  Y+20, r0
    ldi  r31, 0x7a
    ldd  r0, Y+24
    eor  r0, r31
    std  Y+24, r0
    ldd  r0, Y+28
    eor  r0, r17
    std  Y+28, r0
    ldi  r31, 0x2a
    ldd  r0, Y+32
    eor  r0, r31
    std  Y+32, r0
    ldi  r31, 0xf3
    ldd  r0, Y+36
    eor  r0, r31
    std  Y+36, r0
    ldi  r31, 0x19
    ldd  r0, Y+40
    eor  r0, r31
    std  Y+40, r0
    ldd  r0, Y+44
    eor  r0, r25
    std  Y+44, r0
    ldi  r31, 0xe3
    ldd  r0, Y+48
    eor  r0, r31
    std  Y+48, r0
    ldd  r0, Y+52
    eor  r0, r25
    std  Y+52, r0
    ldd  r0, Y+56
    eor  r0, r27
    std  Y+56, r0
    ldd  r0, Y+60
    eor  r0, r20
    std  Y+60, r0
    subi r28, lo8(-64)
    sbci r29, hi8(-64)
    ldi  r31, 0x1b
    ldd  r0, Y+0
    eor  r0, r31
    std  Y+0, r0
    ldd  r0, Y+4
    eor  r0, r20
    std  Y+4, r0
    ldd  r0, Y+8
    eor  r0, r30
    std  Y+8, r0
    ldd  r0, Y+12
    eor  r0, r16
    std  Y+12, r0
    ldi  r31, 0xb1
    ldd  r0, Y+16
    eor  r0, r31
    std  Y+16, r0
    ldd  r0, Y+20
    eor  r0, r16
    std  Y+20, r0
    ldi  r31, 0x99
    ldd  r0, Y+24
    eor  r0, r31
    std  Y+24, r0
    ldd  r0, Y+28
    eor  r0, r17
    std  Y+28, r0
    ldi  r31, 0x31
    ldd  r0, Y+32
    eor  r0, r31
    std  Y+32, r0
    ldd  r0, Y+36
    eor  r0, r25
    std  Y+36, r0
    ldi  r31, 0xba
    ldd  r0, Y+40
    eor  r0, r31
    std  Y+40, r0
    ldd  r0, Y+44
    eor  r0, r17
    std  Y+44, r0
    movw r28, r14
    mov  r31, r13
    subi r31, lo8(-2)
    andi r31, 3
    add  r28, r31
    adc  r29, r1
    subi r28, lo8(-64)
    sbci r29, hi8(-64)
    subi r28, lo8(-64)
    sbci r29, hi8(-64)
    ldd  r0, Y+48
    eor  r0, r18
    std  Y+48, r0
    ldd  r0, Y+60
    eor  r0, r17
    std  Y+60, r0
    subi r28, lo8(-64)
    sbci r29, hi8(-64)
    ldi  r31, 0x07
    ldd  r0, Y+8
    eor  r0, r31
    std  Y+8, r0
    ldi  r31, 0x02
    ldd  r0, Y+16
    eor  r0, r31
    std  Y+16, r0
    ldi  r31, 0x0f
    ldd  r0, Y+20
    eor  r0, r31
    std  Y+20, r0
    ldd  r0, Y+24
    eor  r0, r18
    std  Y+24, r0
    ldd  r0, Y+28
    eor  r0, r17
    std  Y+28, r0
    ldd  r0, Y+32
    eor  r0, r22
    std  Y+32, r0
    ldd  r0, Y+36
    eor  r0, r17
    std  Y+36, r0
    ldd  r0, Y+40
    eor  r0, r23
    std  Y+40, r0
    ldd  r0, Y+44
    eor  r0, r24
    std  Y+44, r0
    ret

.Lpatch_07:
    ldi  r16, 0x70
    ldi  r17, 0x07
    ldi  r18, 0x01
    ldi  r19, 0x03
    ldi  r20, 0xb0
    ldi  r21, 0xc0
    ldi  r22, 0x36
    ldi  r23, 0x6c
    ldi  r24, 0x1c
    ldi  r25, 0x38
    ldi  r26, 0x3c
    ldi  r27, 0x06
    ldi  r30, 0xd4
    movw r28, r14
    mov  r31, r13
    andi r31, 3
    add  r28, r31
    adc  r29, r1
    ldi  r31, 0x0e
    ldd  r0, Y+8
    eor  r0, r31
    std  Y+8, r0
    ldd  r0, Y+20
    eor  r0, r24
    std  Y+20, r0
    ldd  r0, Y+32
    eor  r0, r22
    std  Y+32, r0
    ldi  r31, 0x12
    ldd  r0, Y+40
    eor  r0, r31
    std  Y+40, r0
    ldd  r0, Y+44
    eor  r0, r23
    std  Y+44, r0
    ldd  r0, Y+52
    eor  r0, r24
    std  Y+52, r0
    ldi  r31, 0xd8
    ldd  r0, Y+56
    eor  r0, r31
    std  Y+56, r0
    subi r28, lo8(-64)
    sbci r29, hi8(-64)
    ldi  r31, 0x48
    ldd  r0, Y+0
    eor  r0, r31
    std  Y+0, r0
    ldd  r0, Y+4
    eor  r0, r20
    std  Y+4, r0
    ldd  r0, Y+8
    eor  r0, r25
    std  Y+8, r0
    ldd  r0, Y+12
    eor  r0, r16
    std  Y+12, r0
    ldi  r31, 0x60
    ldd  r0, Y+16
    eor  r0, r31
    std  Y+16, r0
    ldd  r0, Y+20
    eor  r0, r16
    std  Y+20, r0
    ldd  r0, Y+24
    eor  r0, r26
    std  Y+24, r0
    ldd  r0, Y+28
    eor  r0, r21
    std  Y+28, r0
    ldd  r0, Y+32
    eor  r0, r25
    std  Y+32, r0
    ldd  r0, Y+36
    eor  r0, r21
    std  Y+36, r0
    ldd  r0, Y+40
    eor  r0, r30
    std  Y+40, r0
    ldd  r0, Y+44
    eor  r0, r16
    std  Y+44, r0
    ldi  r31, 0xf0
    ldd  r0, Y+48
    eor  r0, r31
    std  Y+48, r0
    ldd  r0, Y+52
    eor  r0, r16
    std  Y+52, r0
    ldi  r31, 0xb8
    ldd  r0, Y+56
    eor  r0, r31
    std  Y+56, r0
    subi r28, lo8(-64)
    sbci r29, hi8(-64)
    ldd  r0, Y+0
    eor  r0, r16
    std  Y+0, r0
    ldd  r0, Y+4
    eor  r0, r16
    std  Y+4, r0
    ldi  r31, 0x18
    ldd  r0, Y+8
    eor  r0, r31
    std  Y+8, r0
    ldi  r31, 0xb8
    ldd  r0, Y+16
    eor  r0, r31
    std  Y+16, r0
    ldd  r0, Y+20
    eor  r0, r20
    std  Y+20, r0
    ldi  r31, 0x78
    ldd  r0, Y+24
    eor  r0, r31
    std  Y+24, r0
    ldd  r0, Y+28
    eor  r0, r16
    std  Y+28, r0
    ldi  r31, 0x58
    ldd  r0, Y+32
    eor  r0, r31
    std  Y+32, r0
    ldd  r0, Y+36
    eor  r0, r16
    std  Y+36, r0
    ldi  r31, 0x98
    ldd  r0, Y+40
    eor  r0, r31
    std  Y+40, r0
    ldd  r0, Y+44
    eor  r0, r20
    std  Y+44, r0
    ldd  r0, Y+52
    eor  r0, r20
    std  Y+52, r0
    subi r28, lo8(-64)
    sbci r29, hi8(-64)
    ldd  r0, Y+8
    eor  r0, r16
    std  Y+8, r0
    ldi  r31, 0x80
    ldd  r0, Y+16
    eor  r0, r31
    std  Y+16, r0
    ldi  r31, 0x40
    ldd  r0, Y+24
    eor  r0, r31
    std  Y+24, r0
    ldi  r31, 0x80
    ldd  r0, Y+32
    eor  r0, r31
    std  Y+32, r0
    ldi  r31, 0xd0
    ldd  r0, Y+40
    eor  r0, r31
    std  Y+40, r0
    movw r28, r14
    mov  r31, r13
    subi r31, lo8(-1)
    andi r31, 3
    add  r28, r31
    adc  r29, r1
    subi r28, lo8(-64)
    sbci r29, hi8(-64)
    ldd  r0, Y+4
    eor  r0, r18
    std  Y+4, r0
    ldd  r0, Y+16
    eor  r0, r19
    std  Y+16, r0
    ldd  r0, Y+24
    eor  r0, r18
    std  Y+24, r0
    ldd  r0, Y+28
    eor  r0, r27
    std  Y+28, r0
    ldd  r0, Y+36
    eor  r0, r18
    std  Y+36, r0
    ldi  r31, 0x0d
    ldd  r0, Y+40
    eor  r0, r31
    std  Y+40, r0
    ldi  r31, 0x04
    ldd  r0, Y+48
    eor  r0, r31
    std  Y+48, r0
    ldi  r31, 0x1b
    ldd  r0, Y+52
    eor  r0, r31
    std  Y+52, r0
    ldd  r0, Y+56
    eor  r0, r19
    std  Y+56, r0
    ldd  r0, Y+60
    eor  r0, r17
    std  Y+60, r0
    subi r28, lo8(-64)
    sbci r29, hi8(-64)
    ldd  r0, Y+0
    eor  r0, r22
    std  Y+0, r0
    ldd  r0, Y+4
    eor  r0, r17
    std  Y+4, r0
    ldi  r31, 0x13
    ldd  r0, Y+8
    eor  r0, r31
    std  Y+8, r0
    ldd  r0, Y+12
    eor  r0, r23
    std  Y+12, r0
    ldd  r0, Y+16
    eor  r0, r19
    std  Y+16, r0
    ldi  r31, 0x1d
    ldd  r0, Y+20
    eor  r0, r31
    std  Y+20, r0
    ldi  r31, 0xdd
    ldd  r0, Y+24
    eor  r0, r31
    std  Y+24, r0
    ldd  r0, Y+28
    eor  r0, r17
    std  Y+28, r0
    ldi  r31, 0x4c
    ldd  r0, Y+32
    eor  r0, r31
    std  Y+32, r0
    ldi  r31, 0xb7
    ldd  r0, Y+36
    eor  r0, r31
    std  Y+36, r0
    ldi  r31, 0x3a
    ldd  r0, Y+40
    eor  r0, r31
    std  Y+40, r0
    ldi  r31, 0x76
    ldd  r0, Y+44
    eor  r0, r31
    std  Y+44, r0
    ldi  r31, 0x67
    ldd  r0, Y+48
    eor  r0, r31
    std  Y+48, r0
    ldi  r31, 0x76
    ldd  r0, Y+52
    eor  r0, r31
    std  Y+52, r0
    ldd  r0, Y+56
    eor  r0, r26
    std  Y+56, r0
    ldd  r0, Y+60
    eor  r0, r21
    std  Y+60, r0
    subi r28, lo8(-64)
    sbci r29, hi8(-64)
    ldi  r31, 0x3f
    ldd  r0, Y+0
    eor  r0, r31
    std  Y+0, r0
    ldd  r0, Y+4
    eor  r0, r21
    std  Y+4, r0
    ldd  r0, Y+8
    eor  r0, r30
    std  Y+8, r0
    ldd  r0, Y+12
    eor  r0, r16
    std  Y+12, r0
    ldi  r31, 0xf3
    ldd  r0, Y+16
    eor  r0, r31
    std  Y+16, r0
    ldd  r0, Y+20
    eor  r0, r16
    std  Y+20, r0
    ldi  r31, 0xba
    ldd  r0, Y+24
    eor  r0, r31
    std  Y+24, r0
    ldd  r0, Y+28
    eor  r0, r17
    std  Y+28, r0
    ldi  r31, 0x73
    ldd  r0, Y+32
    eor  r0, r31
    std  Y+32, r0
    ldi  r31, 0x77
    ldd  r0, Y+36
    eor  r0, r31
    std  Y+36, r0
    ldi  r31, 0x1d
    ldd  r0, Y+40
    eor  r0, r31
    std  Y+40, r0
    ldd  r0, Y+44
    eor  r0, r17
    std  Y+44, r0
    movw r28, r14
    mov  r31, r13
    subi r31, lo8(-2)
    andi r31, 3
    add  r28, r31
    adc  r29, r1
    subi r28, lo8(-64)
    sbci r29, hi8(-64)
    subi r28, lo8(-64)
    sbci r29, hi8(-64)
    ldd  r0, Y+36
    eor  r0, r18
    std  Y+36, r0
    ldd  r0, Y+48
    eor  r0, r19
    std  Y+48, r0
    ldd  r0, Y+56
    eor  r0, r18
    std  Y+56, r0
    ldd  r0, Y+60
    eor  r0, r27
    std  Y+60, r0
    subi r28, lo8(-64)
    sbci r29, hi8(-64)
    ldd  r0, Y+4
    eor  r0, r18
    std  Y+4, r0
    ldi  r31, 0x0d
    ldd  r0, Y+8
    eor  r0, r31
    std  Y+8, r0
    ldi  r31, 0x04
    ldd  r0, Y+16
    eor  r0, r31
    std  Y+16, r0
    ldi  r31, 0x1b
    ldd  r0, Y+20
    eor  r0, r31
    std  Y+20, r0
    ldd  r0, Y+24
    eor  r0, r19
    std  Y+24, r0
    ldd  r0, Y+28
    eor  r0, r17
    std  Y+28, r0
    ldd  r0, Y+32
    eor  r0, r22
    std  Y+32, r0
    ldd  r0, Y+36
    eor  r0, r17
    std  Y+36, r0
    ldi  r31, 0x13
    ldd  r0, Y+40
    eor  r0, r31
    std  Y+40, r0
    ldd  r0, Y+44
    eor  r0, r23
    std  Y+44, r0
    ret
.size hydraCheckNonceAsm, .-hydraCheckNonceAsm

#endif
