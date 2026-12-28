/* High-throughput avr4 SHA-1 engine for ATmega8 / ATmega8A (<= 7,808 B total Flash with UART0 bootloader).
 *
 * Adapted from the ATtiny85 production engine for ATmega8's 1,024-byte SRAM and avr4 core:
 *   - Flat 80-word `ducoW[80]` (320 B in .bss), avoiding stack allocation on 32-bit A76 hits.
 *   - Straight-line 5-cycle `ldd/eor/std` GF(2) patchers (.Lpatch_01, .Lpatch_03, .Lpatch_07)
 *     using precomputed lane pointers (r8..r13), `adiw r28, 60` window stepping, and preloaded
 *     high/low mask registers, plus 2x-unrolled `.Lpatch_08_tab` covering 0x0F and single-carry 0x09.
 *   - Algebraically collapsed Rounds 10..15 (`ducoR10Base[5]`) and 10-round zero-copy fused blocks.
 *   - Checks `workerState` bit 1 in `.bss` (`ST_READY`/`ST_MINING`) for mid-hash preemption.
 */
#include <avr/io.h>
#include "Worker.h"

.section .bss.ducoMega8,"aw",@nobits
.global ducoW
ducoW:
    .skip 320
ducoR10Base:
    .skip 20
ducoReqA76:
    .skip 4
ducoTargetM8:
    .skip 16
ducoCurCand:
    .skip 2

.section .text.ducoMega8,"ax",@progbits
    .balign 2

.extern workerState

.Lsha1_iv_rev:
    .long 0xc3d2e1f0
    .long 0x10325476
    .long 0x98badcfe
    .long 0xefcdab89
    .long 0x67452301

.macro ror2_m8 w
    mov r0, \w
    .rept 2
        lsr r0
        ror \w+3
        ror \w+2
        ror \w+1
        ror \w
    .endr
.endm

.macro rot_a_add_e_m8 a, e
    ror2_m8 \a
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

.macro load_w_add_m8 e
    ld   r0, Z+
    add  \e, r0
    ld   r0, Z+
    adc  \e+1, r0
    ld   r0, Z+
    adc  \e+2, r0
    ld   r0, Z+
    adc  \e+3, r0
.endm

.macro ch_add_m8 b, c, d, accum, add_k0=1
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

.macro par_rk_add_m8 b, c, d, accum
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

.macro maj_k2_add_m8 b, c, d, accum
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

.macro par_step_m8 a, b, c, d, e
    load_w_add_m8 \e
    par_rk_add_m8 \a, \b, \c, \d
    rot_a_add_e_m8 \a, \e
.endm

.macro maj_step_m8 a, b, c, d, e
    load_w_add_m8 \e
    maj_k2_add_m8 \a, \b, \c, \d
    rot_a_add_e_m8 \a, \e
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
    ror2_m8 22
4:  st   Y+, r22
    st   Y+, r23
    st   Y+, r24
    st   Y+, r25
    dec  r18
    brne .Lprep_tloop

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
    load_w_add_m8 2
    ch_add_m8 14, 10, 6, 2, 1
    movw r22, 18
    movw r24, 20
    ror2_m8 22
    lsr  r0
    ror  r25
    ror  r24
    ror  r23
    ror  r22
    add  r2, r25
    adc  r3, r22
    adc  r4, r23
    adc  r5, r24
    ror2_m8 14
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
    ch_add_m8 14, 10, 6, 2, 1
    ror2_m8 14
    ch_add_m8 18, 14, 10, 6, 1
    rot_a_add_e_m8 18, 2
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

.Lcand_sync:
    lds  r18, ducoCurCand + 0
    lds  r19, ducoCurCand + 1
    cp   r18, r24
    cpc  r19, r25
    breq .Lcand_ready
    push r24
    push r25
    subi r18, lo8(-1)
    sbci r19, hi8(-1)
    sts  ducoCurCand + 0, r18
    sts  ducoCurCand + 1, r19
    rcall .Lstep_once
    pop  r25
    pop  r24
    rjmp .Lcand_sync

.Lcand_ready:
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

    ch_add_m8 18, 2, 6, 10, 0
    rot_a_add_e_m8 18, 14

    ch_add_m8 14, 18, 2, 6, 1
    rot_a_add_e_m8 14, 10

    ch_add_m8 10, 14, 18, 2, 1
    rot_a_add_e_m8 10, 6

    ch_add_m8 6, 10, 14, 18, 1
    rot_a_add_e_m8 6, 2

    lds  r0, ducoW + 60
    add  r18, r0
    ldi  r22, 1
    adc  r19, r22
    adc  r20, r1
    adc  r21, r1
    ch_add_m8 2, 6, 10, 14, 1
    rot_a_add_e_m8 2, 18

    ldi  r30, lo8(ducoW + 64)
    ldi  r31, hi8(ducoW + 64)

    load_w_add_m8 14
    ch_add_m8 18, 2, 6, 10, 1
    rot_a_add_e_m8 18, 14

    load_w_add_m8 10
    ch_add_m8 14, 18, 2, 6, 1
    rot_a_add_e_m8 14, 10

    load_w_add_m8 6
    ch_add_m8 10, 14, 18, 2, 1
    rot_a_add_e_m8 10, 6

    load_w_add_m8 2
    rcall .Lload_k1
    par_rk_add_m8 6, 10, 14, 18
    rot_a_add_e_m8 6, 2

    lds  r0, workerState
    sbrs r0, 1
    rjmp .Lmiss_fast
    clt
    rcall .Lten_par
    set
    rcall .Lten_par

    lds  r0, workerState
    sbrs r0, 1
    rjmp .Lmiss_fast
    clt
    rcall .Lten_maj
    set
    rcall .Lten_maj

    lds  r0, workerState
    sbrs r0, 1
    rjmp .Lmiss_fast
    clt
    rcall .Lten_par
    rcall .Lfive_par

    load_w_add_m8 18
    par_rk_add_m8 2, 6, 10, 14
    rot_a_add_e_m8 2, 18

    lds  r0, ducoReqA76 + 0
    cp   r18, r0
    brne .Lmiss_fast
    lds  r0, ducoReqA76 + 1
    cpc  r19, r0
    lds  r0, ducoReqA76 + 2
    cpc  r20, r0
    lds  r0, ducoReqA76 + 3
    cpc  r21, r0
    breq .La76_hit
.Lmiss_fast:
    clr  r24
    pop  r29
    pop  r28
    ret

.La76_hit:
    ldi  r30, lo8(ducoW + 240)
    ldi  r31, hi8(ducoW + 240)
    ldi  r27, 4
    rcall .Lexpand_z_loop

    ldi  r30, lo8(ducoW + 304)
    ldi  r31, hi8(ducoW + 304)
    rcall .Lload_k3
    clt
    rcall .Lfour_tail_par

    ldi  r26, lo8(ducoTargetM8)
    ldi  r27, hi8(ducoTargetM8)
    ldi  r30, 18
    clr  r31
1:  sbiw r30, 4
    ld   r0, X+
    ld   r22, Z+
    cp   r0, r22
    brne .Lmiss_fast
    ld   r0, X+
    ld   r22, Z+
    cp   r0, r22
    brne .Lmiss_fast
    ld   r0, X+
    ld   r22, Z+
    cp   r0, r22
    brne .Lmiss_fast
    ld   r0, X+
    ld   r22, Z+
    cp   r0, r22
    brne .Lmiss_fast
    sbiw r30, 4
    cpi  r30, 2
    brne 1b

    ldi  r24, 1
    pop  r29
    pop  r28
    ret

.Lload_k1:
    ldi  r26, lo8(0x6ed9eba1)
    ldi  r27, hi8(0x6ed9eba1)
    ldi  r28, hlo8(0x6ed9eba1)
    ldi  r29, hhi8(0x6ed9eba1)
    ret

.Lload_k3:
    ldi  r26, lo8(0xca62c1d6)
    ldi  r27, hi8(0xca62c1d6)
    ldi  r28, hlo8(0xca62c1d6)
    ldi  r29, hhi8(0xca62c1d6)
    ret

.Lten_par:
    par_step_m8  2,  6, 10, 14, 18
    par_step_m8 18,  2,  6, 10, 14
    par_step_m8 14, 18,  2,  6, 10
    par_step_m8 10, 14, 18,  2,  6
    par_step_m8  6, 10, 14, 18,  2
.Lfive_par:
    par_step_m8  2,  6, 10, 14, 18
.Lfour_tail_par:
    par_step_m8 18,  2,  6, 10, 14
    par_step_m8 14, 18,  2,  6, 10
    par_step_m8 10, 14, 18,  2,  6
    load_w_add_m8 2
    brts .Lpar_to_maj39
    par_rk_add_m8 6, 10, 14, 18
.Lpar_end:
    rot_a_add_e_m8 6, 2
    ret
.Lpar_to_maj39:
    maj_k2_add_m8 6, 10, 14, 18
    rjmp .Lpar_end

.Lten_maj:
    maj_step_m8  2,  6, 10, 14, 18
    maj_step_m8 18,  2,  6, 10, 14
    maj_step_m8 14, 18,  2,  6, 10
    maj_step_m8 10, 14, 18,  2,  6
    maj_step_m8  6, 10, 14, 18,  2
    maj_step_m8  2,  6, 10, 14, 18
    maj_step_m8 18,  2,  6, 10, 14
    maj_step_m8 14, 18,  2,  6, 10
    maj_step_m8 10, 14, 18,  2,  6
    load_w_add_m8 2
    brts .Lmaj_to_par59
    maj_k2_add_m8 6, 10, 14, 18
.Lmaj_end:
    rot_a_add_e_m8 6, 2
    ret
.Lmaj_to_par59:
    rcall .Lload_k3
    par_rk_add_m8 6, 10, 14, 18
    rjmp .Lmaj_end

.Lexpand60_ducow:
    ldi  r30, lo8(ducoW)
    ldi  r31, hi8(ducoW)
    ldi  r27, 60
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

.Lsetup_patch_base:
    ldi  r24, lo8(ducoW + 64)
    ldi  r25, hi8(ducoW + 64)
    ldi  r18, 3
    cpi  r20, 4
    brne 1f
    adiw r24, 4
    rjmp 2f
1:  sub  r18, r20
2:  ldi  r28, 8
    clr  r29
3:  mov  r19, r18
    andi r19, 3
    movw r26, r24
    add  r26, r19
    adc  r27, r1
    st   Y+, r26
    st   Y+, r27
    inc  r18
    cpi  r28, 14
    brlo 3b
    ret

.Lstep_once:
    lds  r21, ducoW + 60
    subi r21, 0x40
    lsr  r21
    lsr  r21
    lsr  r21
    mov  r20, r21
    dec  r20

    rcall .Lptr_suf_lane
    ld   r18, X
    cpi  r18, '9'
    breq .Lcarry_entry

    mov  r22, r18
    inc  r18
    st   X, r18
    eor  r22, r18

.Ldispatch_patch:
    rcall .Lsetup_patch_base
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

.Lcarry_entry:
    ldi  r18, '0'
    st   X, r18
    tst  r20
    breq .Lgrow_len

    dec  r20
    rcall .Lptr_suf_lane
    ld   r18, X
    cpi  r18, '9'
    breq .Lmulti_carry_loop

    mov  r22, r18
    inc  r18
    st   X, r18
    eor  r22, r18
    push r20
    push r22

    inc  r20
    rcall .Lsetup_patch_base
    rcall .Lpatch_01
    rcall .Lpatch_08_tab

    pop  r22
    pop  r20
    rjmp .Ldispatch_patch

.Lmulti_carry_loop:
    ldi  r18, '0'
    st   X, r18
    dec  r20
    brmi .Lgrow_len
    rcall .Lptr_suf_lane
    ld   r18, X
    cpi  r18, '9'
    breq .Lmulti_carry_loop
    inc  r18
    st   X, r18
    rjmp .Lexpand60_ducow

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
    lds  r18, ducoW + 60
    subi r18, lo8(-8)
    sts  ducoW + 60, r18
    rjmp .Lexpand60_ducow

.Lpatch_08_tab:
    ldi  r30, lo8(.Ltab_08)
    ldi  r31, hi8(.Ltab_08)
    ldi  r28, 8
    clr  r29
1:  ld   r26, Y+
    ld   r27, Y+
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
3:  cpi  r28, 14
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
    movw r28, r8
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
    adiw r28, 60
    ldi  r31, 0x18
    ldd  r0, Y+4
    eor  r0, r31
    std  Y+4, r0
    ldd  r0, Y+8
    eor  r0, r18
    std  Y+8, r0
    ldd  r0, Y+12
    eor  r0, r25
    std  Y+12, r0
    ldd  r0, Y+16
    eor  r0, r16
    std  Y+16, r0
    ldi  r31, 0xa0
    ldd  r0, Y+20
    eor  r0, r31
    std  Y+20, r0
    ldd  r0, Y+24
    eor  r0, r16
    std  Y+24, r0
    ldd  r0, Y+28
    eor  r0, r30
    std  Y+28, r0
    ldd  r0, Y+32
    eor  r0, r19
    std  Y+32, r0
    ldd  r0, Y+36
    eor  r0, r25
    std  Y+36, r0
    ldd  r0, Y+40
    eor  r0, r19
    std  Y+40, r0
    ldi  r31, 0x9c
    ldd  r0, Y+44
    eor  r0, r31
    std  Y+44, r0
    ldd  r0, Y+48
    eor  r0, r16
    std  Y+48, r0
    ldi  r31, 0x90
    ldd  r0, Y+52
    eor  r0, r31
    std  Y+52, r0
    ldd  r0, Y+56
    eor  r0, r16
    std  Y+56, r0
    ldd  r0, Y+60
    eor  r0, r26
    std  Y+60, r0
    adiw r28, 60
    ldd  r0, Y+8
    eor  r0, r16
    std  Y+8, r0
    ldd  r0, Y+12
    eor  r0, r16
    std  Y+12, r0
    ldi  r31, 0x68
    ldd  r0, Y+16
    eor  r0, r31
    std  Y+16, r0
    ldd  r0, Y+24
    eor  r0, r26
    std  Y+24, r0
    ldd  r0, Y+28
    eor  r0, r18
    std  Y+28, r0
    ldi  r31, 0xc8
    ldd  r0, Y+32
    eor  r0, r31
    std  Y+32, r0
    ldd  r0, Y+36
    eor  r0, r16
    std  Y+36, r0
    ldi  r31, 0xa8
    ldd  r0, Y+40
    eor  r0, r31
    std  Y+40, r0
    ldd  r0, Y+44
    eor  r0, r16
    std  Y+44, r0
    ldi  r31, 0xe8
    ldd  r0, Y+48
    eor  r0, r31
    std  Y+48, r0
    ldd  r0, Y+52
    eor  r0, r18
    std  Y+52, r0
    ldd  r0, Y+60
    eor  r0, r18
    std  Y+60, r0
    adiw r28, 60
    ldd  r0, Y+20
    eor  r0, r16
    std  Y+20, r0
    ldi  r31, 0x80
    ldd  r0, Y+28
    eor  r0, r31
    std  Y+28, r0
    ldi  r31, 0xc0
    ldd  r0, Y+36
    eor  r0, r31
    std  Y+36, r0
    ldi  r31, 0x80
    ldd  r0, Y+44
    eor  r0, r31
    std  Y+44, r0
    ldi  r31, 0xf0
    ldd  r0, Y+52
    eor  r0, r31
    std  Y+52, r0
    movw r28, r10
    adiw r28, 60
    ldd  r0, Y+32
    eor  r0, r17
    std  Y+32, r0
    ldd  r0, Y+44
    eor  r0, r20
    std  Y+44, r0
    ldd  r0, Y+52
    eor  r0, r17
    std  Y+52, r0
    ldi  r31, 0x05
    ldd  r0, Y+56
    eor  r0, r31
    std  Y+56, r0
    adiw r28, 60
    ldd  r0, Y+4
    eor  r0, r17
    std  Y+4, r0
    ldd  r0, Y+8
    eor  r0, r22
    std  Y+8, r0
    ldd  r0, Y+12
    eor  r0, r17
    std  Y+12, r0
    ldd  r0, Y+16
    eor  r0, r23
    std  Y+16, r0
    ldd  r0, Y+20
    eor  r0, r24
    std  Y+20, r0
    ldd  r0, Y+28
    eor  r0, r21
    std  Y+28, r0
    ldi  r31, 0x29
    ldd  r0, Y+32
    eor  r0, r31
    std  Y+32, r0
    ldd  r0, Y+36
    eor  r0, r17
    std  Y+36, r0
    ldi  r31, 0x19
    ldd  r0, Y+40
    eor  r0, r31
    std  Y+40, r0
    ldi  r31, 0x51
    ldd  r0, Y+44
    eor  r0, r31
    std  Y+44, r0
    ldd  r0, Y+48
    eor  r0, r25
    std  Y+48, r0
    ldd  r0, Y+52
    eor  r0, r27
    std  Y+52, r0
    ldi  r31, 0xa1
    ldd  r0, Y+56
    eor  r0, r31
    std  Y+56, r0
    ldd  r0, Y+60
    eor  r0, r27
    std  Y+60, r0
    adiw r28, 60
    ldd  r0, Y+4
    eor  r0, r30
    std  Y+4, r0
    ldd  r0, Y+8
    eor  r0, r19
    std  Y+8, r0
    ldi  r31, 0x09
    ldd  r0, Y+12
    eor  r0, r31
    std  Y+12, r0
    ldd  r0, Y+16
    eor  r0, r19
    std  Y+16, r0
    ldi  r31, 0x9c
    ldd  r0, Y+20
    eor  r0, r31
    std  Y+20, r0
    ldd  r0, Y+24
    eor  r0, r16
    std  Y+24, r0
    ldi  r31, 0x90
    ldd  r0, Y+28
    eor  r0, r31
    std  Y+28, r0
    ldd  r0, Y+32
    eor  r0, r16
    std  Y+32, r0
    ldd  r0, Y+36
    eor  r0, r26
    std  Y+36, r0
    ldd  r0, Y+40
    eor  r0, r17
    std  Y+40, r0
    ldd  r0, Y+44
    eor  r0, r16
    std  Y+44, r0
    ldd  r0, Y+48
    eor  r0, r27
    std  Y+48, r0
    ldi  r31, 0x69
    ldd  r0, Y+52
    eor  r0, r31
    std  Y+52, r0
    ldd  r0, Y+56
    eor  r0, r17
    std  Y+56, r0
    movw r28, r12
    adiw r28, 60
    adiw r28, 60
    adiw r28, 60
    ldd  r0, Y+8
    eor  r0, r17
    std  Y+8, r0
    ldd  r0, Y+20
    eor  r0, r20
    std  Y+20, r0
    ldd  r0, Y+28
    eor  r0, r17
    std  Y+28, r0
    ldi  r31, 0x05
    ldd  r0, Y+32
    eor  r0, r31
    std  Y+32, r0
    ldd  r0, Y+40
    eor  r0, r17
    std  Y+40, r0
    ldd  r0, Y+44
    eor  r0, r22
    std  Y+44, r0
    ldd  r0, Y+48
    eor  r0, r17
    std  Y+48, r0
    ldd  r0, Y+52
    eor  r0, r23
    std  Y+52, r0
    ldd  r0, Y+56
    eor  r0, r24
    std  Y+56, r0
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
    movw r28, r8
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
    adiw r28, 60
    ldi  r31, 0x28
    ldd  r0, Y+4
    eor  r0, r31
    std  Y+4, r0
    ldd  r0, Y+8
    eor  r0, r19
    std  Y+8, r0
    ldd  r0, Y+12
    eor  r0, r26
    std  Y+12, r0
    ldd  r0, Y+16
    eor  r0, r16
    std  Y+16, r0
    ldi  r31, 0xe0
    ldd  r0, Y+20
    eor  r0, r31
    std  Y+20, r0
    ldd  r0, Y+24
    eor  r0, r16
    std  Y+24, r0
    ldd  r0, Y+28
    eor  r0, r27
    std  Y+28, r0
    ldd  r0, Y+32
    eor  r0, r20
    std  Y+32, r0
    ldd  r0, Y+36
    eor  r0, r26
    std  Y+36, r0
    ldd  r0, Y+40
    eor  r0, r20
    std  Y+40, r0
    ldd  r0, Y+44
    eor  r0, r30
    std  Y+44, r0
    ldd  r0, Y+48
    eor  r0, r16
    std  Y+48, r0
    ldi  r31, 0xb0
    ldd  r0, Y+52
    eor  r0, r31
    std  Y+52, r0
    ldd  r0, Y+56
    eor  r0, r16
    std  Y+56, r0
    ldi  r31, 0x98
    ldd  r0, Y+60
    eor  r0, r31
    std  Y+60, r0
    adiw r28, 60
    ldd  r0, Y+8
    eor  r0, r16
    std  Y+8, r0
    ldd  r0, Y+12
    eor  r0, r16
    std  Y+12, r0
    ldi  r31, 0xb8
    ldd  r0, Y+16
    eor  r0, r31
    std  Y+16, r0
    ldi  r31, 0x98
    ldd  r0, Y+24
    eor  r0, r31
    std  Y+24, r0
    ldd  r0, Y+28
    eor  r0, r19
    std  Y+28, r0
    ldi  r31, 0x58
    ldd  r0, Y+32
    eor  r0, r31
    std  Y+32, r0
    ldd  r0, Y+36
    eor  r0, r16
    std  Y+36, r0
    ldi  r31, 0xf8
    ldd  r0, Y+40
    eor  r0, r31
    std  Y+40, r0
    ldd  r0, Y+44
    eor  r0, r16
    std  Y+44, r0
    ldi  r31, 0x38
    ldd  r0, Y+48
    eor  r0, r31
    std  Y+48, r0
    ldd  r0, Y+52
    eor  r0, r19
    std  Y+52, r0
    ldd  r0, Y+60
    eor  r0, r19
    std  Y+60, r0
    adiw r28, 60
    ldd  r0, Y+20
    eor  r0, r16
    std  Y+20, r0
    ldi  r31, 0x80
    ldd  r0, Y+28
    eor  r0, r31
    std  Y+28, r0
    ldi  r31, 0x40
    ldd  r0, Y+36
    eor  r0, r31
    std  Y+36, r0
    ldi  r31, 0x80
    ldd  r0, Y+44
    eor  r0, r31
    std  Y+44, r0
    ldi  r31, 0x10
    ldd  r0, Y+52
    eor  r0, r31
    std  Y+52, r0
    movw r28, r10
    adiw r28, 60
    ldd  r0, Y+20
    eor  r0, r18
    std  Y+20, r0
    ldd  r0, Y+32
    eor  r0, r17
    std  Y+32, r0
    ldi  r31, 0x07
    ldd  r0, Y+44
    eor  r0, r31
    std  Y+44, r0
    ldi  r31, 0x02
    ldd  r0, Y+52
    eor  r0, r31
    std  Y+52, r0
    ldi  r31, 0x0f
    ldd  r0, Y+56
    eor  r0, r31
    std  Y+56, r0
    ldd  r0, Y+60
    eor  r0, r18
    std  Y+60, r0
    adiw r28, 60
    ldd  r0, Y+4
    eor  r0, r17
    std  Y+4, r0
    ldd  r0, Y+8
    eor  r0, r22
    std  Y+8, r0
    ldd  r0, Y+12
    eor  r0, r17
    std  Y+12, r0
    ldd  r0, Y+16
    eor  r0, r23
    std  Y+16, r0
    ldd  r0, Y+20
    eor  r0, r24
    std  Y+20, r0
    ldd  r0, Y+24
    eor  r0, r18
    std  Y+24, r0
    ldd  r0, Y+28
    eor  r0, r21
    std  Y+28, r0
    ldi  r31, 0x7a
    ldd  r0, Y+32
    eor  r0, r31
    std  Y+32, r0
    ldd  r0, Y+36
    eor  r0, r17
    std  Y+36, r0
    ldi  r31, 0x2a
    ldd  r0, Y+40
    eor  r0, r31
    std  Y+40, r0
    ldi  r31, 0xf3
    ldd  r0, Y+44
    eor  r0, r31
    std  Y+44, r0
    ldi  r31, 0x19
    ldd  r0, Y+48
    eor  r0, r31
    std  Y+48, r0
    ldd  r0, Y+52
    eor  r0, r25
    std  Y+52, r0
    ldi  r31, 0xe3
    ldd  r0, Y+56
    eor  r0, r31
    std  Y+56, r0
    ldd  r0, Y+60
    eor  r0, r25
    std  Y+60, r0
    adiw r28, 60
    ldd  r0, Y+4
    eor  r0, r27
    std  Y+4, r0
    ldd  r0, Y+8
    eor  r0, r20
    std  Y+8, r0
    ldi  r31, 0x1b
    ldd  r0, Y+12
    eor  r0, r31
    std  Y+12, r0
    ldd  r0, Y+16
    eor  r0, r20
    std  Y+16, r0
    ldd  r0, Y+20
    eor  r0, r30
    std  Y+20, r0
    ldd  r0, Y+24
    eor  r0, r16
    std  Y+24, r0
    ldi  r31, 0xb1
    ldd  r0, Y+28
    eor  r0, r31
    std  Y+28, r0
    ldd  r0, Y+32
    eor  r0, r16
    std  Y+32, r0
    ldi  r31, 0x99
    ldd  r0, Y+36
    eor  r0, r31
    std  Y+36, r0
    ldd  r0, Y+40
    eor  r0, r17
    std  Y+40, r0
    ldi  r31, 0x31
    ldd  r0, Y+44
    eor  r0, r31
    std  Y+44, r0
    ldd  r0, Y+48
    eor  r0, r25
    std  Y+48, r0
    ldi  r31, 0xba
    ldd  r0, Y+52
    eor  r0, r31
    std  Y+52, r0
    ldd  r0, Y+56
    eor  r0, r17
    std  Y+56, r0
    movw r28, r12
    adiw r28, 60
    adiw r28, 60
    ldd  r0, Y+56
    eor  r0, r18
    std  Y+56, r0
    adiw r28, 60
    ldd  r0, Y+8
    eor  r0, r17
    std  Y+8, r0
    ldi  r31, 0x07
    ldd  r0, Y+20
    eor  r0, r31
    std  Y+20, r0
    ldi  r31, 0x02
    ldd  r0, Y+28
    eor  r0, r31
    std  Y+28, r0
    ldi  r31, 0x0f
    ldd  r0, Y+32
    eor  r0, r31
    std  Y+32, r0
    ldd  r0, Y+36
    eor  r0, r18
    std  Y+36, r0
    ldd  r0, Y+40
    eor  r0, r17
    std  Y+40, r0
    ldd  r0, Y+44
    eor  r0, r22
    std  Y+44, r0
    ldd  r0, Y+48
    eor  r0, r17
    std  Y+48, r0
    ldd  r0, Y+52
    eor  r0, r23
    std  Y+52, r0
    ldd  r0, Y+56
    eor  r0, r24
    std  Y+56, r0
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
    movw r28, r8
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
    adiw r28, 60
    ldi  r31, 0x48
    ldd  r0, Y+4
    eor  r0, r31
    std  Y+4, r0
    ldd  r0, Y+8
    eor  r0, r20
    std  Y+8, r0
    ldd  r0, Y+12
    eor  r0, r25
    std  Y+12, r0
    ldd  r0, Y+16
    eor  r0, r16
    std  Y+16, r0
    ldi  r31, 0x60
    ldd  r0, Y+20
    eor  r0, r31
    std  Y+20, r0
    ldd  r0, Y+24
    eor  r0, r16
    std  Y+24, r0
    ldd  r0, Y+28
    eor  r0, r26
    std  Y+28, r0
    ldd  r0, Y+32
    eor  r0, r21
    std  Y+32, r0
    ldd  r0, Y+36
    eor  r0, r25
    std  Y+36, r0
    ldd  r0, Y+40
    eor  r0, r21
    std  Y+40, r0
    ldd  r0, Y+44
    eor  r0, r30
    std  Y+44, r0
    ldd  r0, Y+48
    eor  r0, r16
    std  Y+48, r0
    ldi  r31, 0xf0
    ldd  r0, Y+52
    eor  r0, r31
    std  Y+52, r0
    ldd  r0, Y+56
    eor  r0, r16
    std  Y+56, r0
    ldi  r31, 0xb8
    ldd  r0, Y+60
    eor  r0, r31
    std  Y+60, r0
    adiw r28, 60
    ldd  r0, Y+8
    eor  r0, r16
    std  Y+8, r0
    ldd  r0, Y+12
    eor  r0, r16
    std  Y+12, r0
    ldi  r31, 0x18
    ldd  r0, Y+16
    eor  r0, r31
    std  Y+16, r0
    ldi  r31, 0xb8
    ldd  r0, Y+24
    eor  r0, r31
    std  Y+24, r0
    ldd  r0, Y+28
    eor  r0, r20
    std  Y+28, r0
    ldi  r31, 0x78
    ldd  r0, Y+32
    eor  r0, r31
    std  Y+32, r0
    ldd  r0, Y+36
    eor  r0, r16
    std  Y+36, r0
    ldi  r31, 0x58
    ldd  r0, Y+40
    eor  r0, r31
    std  Y+40, r0
    ldd  r0, Y+44
    eor  r0, r16
    std  Y+44, r0
    ldi  r31, 0x98
    ldd  r0, Y+48
    eor  r0, r31
    std  Y+48, r0
    ldd  r0, Y+52
    eor  r0, r20
    std  Y+52, r0
    ldd  r0, Y+60
    eor  r0, r20
    std  Y+60, r0
    adiw r28, 60
    ldd  r0, Y+20
    eor  r0, r16
    std  Y+20, r0
    ldi  r31, 0x80
    ldd  r0, Y+28
    eor  r0, r31
    std  Y+28, r0
    ldi  r31, 0x40
    ldd  r0, Y+36
    eor  r0, r31
    std  Y+36, r0
    ldi  r31, 0x80
    ldd  r0, Y+44
    eor  r0, r31
    std  Y+44, r0
    ldi  r31, 0xd0
    ldd  r0, Y+52
    eor  r0, r31
    std  Y+52, r0
    movw r28, r10
    adiw r28, 60
    ldd  r0, Y+8
    eor  r0, r18
    std  Y+8, r0
    ldd  r0, Y+20
    eor  r0, r19
    std  Y+20, r0
    ldd  r0, Y+28
    eor  r0, r18
    std  Y+28, r0
    ldd  r0, Y+32
    eor  r0, r27
    std  Y+32, r0
    ldd  r0, Y+40
    eor  r0, r18
    std  Y+40, r0
    ldi  r31, 0x0d
    ldd  r0, Y+44
    eor  r0, r31
    std  Y+44, r0
    ldi  r31, 0x04
    ldd  r0, Y+52
    eor  r0, r31
    std  Y+52, r0
    ldi  r31, 0x1b
    ldd  r0, Y+56
    eor  r0, r31
    std  Y+56, r0
    ldd  r0, Y+60
    eor  r0, r19
    std  Y+60, r0
    adiw r28, 60
    ldd  r0, Y+4
    eor  r0, r17
    std  Y+4, r0
    ldd  r0, Y+8
    eor  r0, r22
    std  Y+8, r0
    ldd  r0, Y+12
    eor  r0, r17
    std  Y+12, r0
    ldi  r31, 0x13
    ldd  r0, Y+16
    eor  r0, r31
    std  Y+16, r0
    ldd  r0, Y+20
    eor  r0, r23
    std  Y+20, r0
    ldd  r0, Y+24
    eor  r0, r19
    std  Y+24, r0
    ldi  r31, 0x1d
    ldd  r0, Y+28
    eor  r0, r31
    std  Y+28, r0
    ldi  r31, 0xdd
    ldd  r0, Y+32
    eor  r0, r31
    std  Y+32, r0
    ldd  r0, Y+36
    eor  r0, r17
    std  Y+36, r0
    ldi  r31, 0x4c
    ldd  r0, Y+40
    eor  r0, r31
    std  Y+40, r0
    ldi  r31, 0xb7
    ldd  r0, Y+44
    eor  r0, r31
    std  Y+44, r0
    ldi  r31, 0x3a
    ldd  r0, Y+48
    eor  r0, r31
    std  Y+48, r0
    ldi  r31, 0x76
    ldd  r0, Y+52
    eor  r0, r31
    std  Y+52, r0
    ldi  r31, 0x67
    ldd  r0, Y+56
    eor  r0, r31
    std  Y+56, r0
    ldi  r31, 0x76
    ldd  r0, Y+60
    eor  r0, r31
    std  Y+60, r0
    adiw r28, 60
    ldd  r0, Y+4
    eor  r0, r26
    std  Y+4, r0
    ldd  r0, Y+8
    eor  r0, r21
    std  Y+8, r0
    ldi  r31, 0x3f
    ldd  r0, Y+12
    eor  r0, r31
    std  Y+12, r0
    ldd  r0, Y+16
    eor  r0, r21
    std  Y+16, r0
    ldd  r0, Y+20
    eor  r0, r30
    std  Y+20, r0
    ldd  r0, Y+24
    eor  r0, r16
    std  Y+24, r0
    ldi  r31, 0xf3
    ldd  r0, Y+28
    eor  r0, r31
    std  Y+28, r0
    ldd  r0, Y+32
    eor  r0, r16
    std  Y+32, r0
    ldi  r31, 0xba
    ldd  r0, Y+36
    eor  r0, r31
    std  Y+36, r0
    ldd  r0, Y+40
    eor  r0, r17
    std  Y+40, r0
    ldi  r31, 0x73
    ldd  r0, Y+44
    eor  r0, r31
    std  Y+44, r0
    ldi  r31, 0x77
    ldd  r0, Y+48
    eor  r0, r31
    std  Y+48, r0
    ldi  r31, 0x1d
    ldd  r0, Y+52
    eor  r0, r31
    std  Y+52, r0
    ldd  r0, Y+56
    eor  r0, r17
    std  Y+56, r0
    movw r28, r12
    adiw r28, 60
    adiw r28, 60
    ldd  r0, Y+44
    eor  r0, r18
    std  Y+44, r0
    ldd  r0, Y+56
    eor  r0, r19
    std  Y+56, r0
    adiw r28, 60
    ldd  r0, Y+4
    eor  r0, r18
    std  Y+4, r0
    ldd  r0, Y+8
    eor  r0, r27
    std  Y+8, r0
    ldd  r0, Y+16
    eor  r0, r18
    std  Y+16, r0
    ldi  r31, 0x0d
    ldd  r0, Y+20
    eor  r0, r31
    std  Y+20, r0
    ldi  r31, 0x04
    ldd  r0, Y+28
    eor  r0, r31
    std  Y+28, r0
    ldi  r31, 0x1b
    ldd  r0, Y+32
    eor  r0, r31
    std  Y+32, r0
    ldd  r0, Y+36
    eor  r0, r19
    std  Y+36, r0
    ldd  r0, Y+40
    eor  r0, r17
    std  Y+40, r0
    ldd  r0, Y+44
    eor  r0, r22
    std  Y+44, r0
    ldd  r0, Y+48
    eor  r0, r17
    std  Y+48, r0
    ldi  r31, 0x13
    ldd  r0, Y+52
    eor  r0, r31
    std  Y+52, r0
    ldd  r0, Y+56
    eor  r0, r23
    std  Y+56, r0
    ret
.size hydraCheckNonceAsm, .-hydraCheckNonceAsm
