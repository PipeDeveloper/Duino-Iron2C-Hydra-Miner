/* SHA-1 compression & fused decade search specialized for ATmega328P (AVR5e, DS40002061B).
 *
 * Hardware & ISA optimizations:
 * 1. Unrolled 10-step direct-call Gray sequencer in hydraSearchDecade5 (zero LPMs, zero IJMPs,
 *    out-of-line hit stubs so hot miss path executes zero extra rjmps) + inlined Rounds 16..32.
 * 2. 2-cycle AVR5e hardware MUL (x64 and x32) in Round 11..12 collapse (14 cycles vs 22 cycles).
 * 3. Partial 8-bit backward cone in Round 74 + Round 75 fast LSB filter (saves 15 cycles on
 *    255/256 candidates, reconstructing full 32-bit E75_ready and C76 in .Lfinish_r75 on 1/256 hits).
 * 4. 1-cycle GPIOR0..GPIOR2 loop scratch state and function ordering keeping every rcall < 1.9 KB.
 */
#include <avr/io.h>

.section .text.hydraSha1PassesFilter,"ax",@progbits

.extern ducoJob
.extern hydraDeltaOffsets
.extern hydraDelta4_1_d5
.extern hydraDelta4_2_d5
.extern hydraDelta4_4_d5
.extern hydraDelta4_8_d5

/* .balign 64 keeps all 40 bytes inside one 256-byte page in .text (0 B SRAM). */
    .balign 64
.Lgray_tables:
.Lgray_fwd:
    .byte 0, 3,  8, 0,  9, 3,  1, 1,  3, 0
    .byte 2, 2,  6, 0,  7, 1,  5, 0,  4, 0xFF
.Lgray_rev:
    .byte 4, 0,  5, 1,  7, 0,  6, 2,  2, 0
    .byte 3, 1,  1, 3,  9, 0,  8, 3,  0, 0xFF
    .balign 2

.macro ch_no_k b, c, d, accum
    movw r22, \c
    movw r24, \c+2
    .irp i,0,1,2,3
        eor 22+\i, \d+\i
        and 22+\i, \b+\i
        eor 22+\i, \d+\i
    .endr
    add \accum,   r22
    adc \accum+1, r23
    adc \accum+2, r24
    adc \accum+3, r25
.endm

.macro add_function t, b, c, d, accum, d5mode=0
    .if (\t) < 20
        movw r22, \c
        movw r24, \c+2
    .elseif (\t) >= 40 && (\t) < 60
        movw r22, \b
        movw r24, \b+2
        movw r26, \b
        movw r28, \b+2
    .else
        movw r22, \b
        movw r24, \b+2
    .endif
    .irp i,0,1,2,3
        .if (\t) < 20
            eor 22+\i, \d+\i
            and 22+\i, \b+\i
            eor 22+\i, \d+\i
        .elseif (\t) >= 40 && (\t) < 60
            or  22+\i, \c+\i
            and 22+\i, \d+\i
            and 26+\i, \c+\i
            or  22+\i, 26+\i
        .else
            eor 22+\i, \c+\i
            eor 22+\i, \d+\i
        .endif
    .endr
    .if (\t) < 20
        .set .Lk, 0x5a827999
    .elseif (\t) < 40
        .set .Lk, 0x6ed9eba1
    .elseif (\t) < 60
        .set .Lk, 0x8f1bbcdc
    .else
        .set .Lk, 0xca62c1d6
    .endif
    .set .Lfolded, ((\t) == 16 || (\t) == 17 || (\t) == 20 || (\t) == 23)
    .if (\d5mode) != 0
        .if (\t) == 18 || (\t) == 21 || (\t) == 24 || (\t) == 26 || (\t) == 29 || (\t) == 32
            .set .Lfolded, 1
        .endif
    .endif
    .if !.Lfolded
        subi r22, lo8(-.Lk)
        sbci r23, hi8(-.Lk)
        sbci r24, hlo8(-.Lk)
        sbci r25, hhi8(-.Lk)
    .endif
    add \accum,   r22
    adc \accum+1, r23
    adc \accum+2, r24
    adc \accum+3, r25
.endm

/* r0 retains the next wraparound bit for a further rotate of the same word. */
.macro ror2 word
    mov r0, \word
    .rept 2
        lsr r0
        ror \word+3
        ror \word+2
        ror \word+1
        ror \word
    .endr
.endm

.macro rot_a_add_e a, e
    ror2 \a
    movw r22, \a
    movw r24, \a+2
    lsr r0
    ror r25
    ror r24
    ror r23
    ror r22
    add \e,   r25
    adc \e+1, r22
    adc \e+2, r23
    adc \e+3, r24
.endm

.macro round t, a, b, c, d, e
    .if (\t) == 12
        adiw r30, 12       /* W12..W14 contain zero padding. */
    .elseif (\t) == 15
        /* W15 = (40 + length) * 8 <= 360: upper two bytes are 0x0000. */
        ld   r0, Z+
        add  \e, r0
        ld   r0, Z+
        adc  \e+1, r0
        adc  \e+2, r1
        adc  \e+3, r1
        adiw r30, 2
    .elseif (\t) > 15
        ld r0, Z+
        add \e, r0
        .irp i,1,2,3
            ld r0, Z+
            adc \e+\i, r0
        .endr
    .endif
    add_function (\t+1), \a, \b, \c, \d
    rot_a_add_e \a, \e
.endm

/* Specialized 5-digit decade round for t in 16..32:
 * Z enters at &words[16], advances to &words[18] after t=17, and stays anchored at
 * &words[18] while X+ supplies wkd5[0..5] for t in {18, 21, 24, 26, 29, 32}. */
.macro round_d5 t, a, b, c, d, e
    .if (\t) == 16 || (\t) == 17
        ld r0, Z+
        add \e, r0
        .irp i,1,2,3
            ld r0, Z+
            adc \e+\i, r0
        .endr
    .elseif (\t) == 18 || (\t) == 21 || (\t) == 24 || (\t) == 26 || (\t) == 29 || (\t) == 32
        ld r0, X+
        add \e, r0
        .irp i,1,2,3
            ld r0, X+
            adc \e+\i, r0
        .endr
    .else
        .set .Ldisp, 4 * ((\t) - 18)
        ldd r0, Z+.Ldisp
        add \e, r0
        .irp i,1,2,3
            ldd r0, Z+(.Ldisp+\i)
            adc \e+\i, r0
        .endr
    .endif
    add_function (\t+1), \a, \b, \c, \d, 1
    rot_a_add_e \a, \e
.endm

.macro five_rounds first
    round \first,    2, 6,10,14,18
    round \first+1, 18, 2, 6,10,14
    round \first+2, 14,18, 2, 6,10
    round \first+3, 10,14,18, 2, 6
    round \first+4,  6,10,14,18, 2
.endm

.macro five_rounds_d5 first
    round_d5 \first,    2, 6,10,14,18
    round_d5 \first+1, 18, 2, 6,10,14
    round_d5 \first+2, 14,18, 2, 6,10
    round_d5 \first+3, 10,14,18, 2, 6
    round_d5 \first+4,  6,10,14,18, 2
.endm

/* --------------------------------------------------------------------------
 * Single-nonce check (cold tail / fallback):
 * bool hydraSha1PassesFilter(words10, round12Base, hitState, requiredA76)
 * Uses full-range call so hot functions below stay tightly clustered.
 * -------------------------------------------------------------------------- */
.global hydraSha1PassesFilter
.type hydraSha1PassesFilter,@function
hydraSha1PassesFilter:
    push r28
    push r29
    .irp reg,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17
        push \reg
    .endr
    push r21    /* Y+4: hitState hi */
    push r20    /* Y+3: hitState lo */
    push r19    /* Y+2: requiredA76 hi */
    push r18    /* Y+1: requiredA76 lo */

    movw r30, r24
    movw r26, r22
    .irp reg,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21
        ld \reg, X+
    .endr

    ld  r0, Z+
    add r18, r0
    .irp i,1,2,3
        ld  r0, Z+
        adc 18+\i, r0
    .endr
    ld  r0, Z+
    add r14, r0
    .irp i,1,2,3
        ld  r0, Z+
        adc 14+\i, r0
    .endr

    ch_no_k 18, 2, 6, 10
    rot_a_add_e 18, 14

    round 12, 14,18, 2, 6,10
    round 13, 10,14,18, 2, 6
    round 14,  6,10,14,18, 2
    round 15,  2, 6,10,14,18

    call .Lrounds16_32_short

    in  r28, _SFR_IO_ADDR(SPL)
    in  r29, _SFR_IO_ADDR(SPH)
    ldd r26, Y+1
    ldd r27, Y+2
    ld  r24, X
    cp  r25, r24
    brne .Lsingle_miss

    call .Lfinish_r75
    in  r28, _SFR_IO_ADDR(SPL)
    in  r29, _SFR_IO_ADDR(SPH)
    ldd r26, Y+1
    ldd r27, Y+2
    ld  r0, X+
    cp  r18, r0
    .irp i,1,2,3
        ld  r0, X+
        cpc 18+\i, r0
    .endr
    brne .Lsingle_miss

    ldd r26, Y+3
    ldd r27, Y+4
    .irp reg,18,19,20,21,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17
        st X+, \reg
    .endr
    ldi r24, 1
    rjmp .Lsingle_ret
.Lsingle_miss:
    clr r24
.Lsingle_ret:
    .rept 4
        pop r0
    .endr
    .irp reg,17,16,15,14,13,12,11,10,9,8,7,6,5,4,3,2
        pop \reg
    .endr
    pop r29
    pop r28
    ret
.size hydraSha1PassesFilter, .-hydraSha1PassesFilter

/* --------------------------------------------------------------------------
 * Fused 10-nonce unrolled Gray decade search for 5-digit nonces (10000..65500):
 * uint8_t hydraSearchDecade5(uint32_t *hitState, uint8_t reverseFlag)
 * -------------------------------------------------------------------------- */
.macro d5_fstep digit, step_idx, next_delta=0
    ldi   r25, \digit
    rcall .Leval_d5_candidate
    breq  .Ld5_fhit_\step_idx
    .if (\step_idx) < 9
        call \next_delta
    .endif
.endm

.macro d5_rstep digit, step_idx, next_delta=0
    ldi   r25, \digit
    rcall .Leval_d5_candidate
    breq  .Ld5_rhit_\step_idx
    .if (\step_idx) < 9
        call \next_delta
    .endif
.endm

.global hydraSearchDecade5
.type hydraSearchDecade5,@function
hydraSearchDecade5:
    push r28
    push r29
    .irp reg,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17
        push \reg
    .endr

    lds  r0, ducoJob + 392
    out  _SFR_IO_ADDR(GPIOR0), r0       /* GPIOR0 = requiredA76[0] */
    push r25                            /* hitState hi */
    push r24                            /* hitState lo */

    tst  r22
    breq .Ld5_fwd_seq
    rjmp .Ld5_rev_seq

.Ld5_fwd_seq:
    /* Forward Gray sequence: 0 -> 8 -> 9 -> 1 -> 3 -> 2 -> 6 -> 7 -> 5 -> 4 */
    d5_fstep 0, 0, hydraDelta4_8_d5
    d5_fstep 8, 1, hydraDelta4_1_d5
    d5_fstep 9, 2, hydraDelta4_8_d5
    d5_fstep 1, 3, hydraDelta4_2_d5
    d5_fstep 3, 4, hydraDelta4_1_d5
    d5_fstep 2, 5, hydraDelta4_4_d5
    d5_fstep 6, 6, hydraDelta4_1_d5
    d5_fstep 7, 7, hydraDelta4_2_d5
    d5_fstep 5, 8, hydraDelta4_1_d5
    d5_fstep 4, 9
    rjmp .Ld5_all_missed

    .irp k,0,1,2,3,4,5,6,7,8,9
    .Ld5_fhit_\k:
        ldi  r24, \k
        rjmp .Ld5_found
    .endr

.Ld5_rev_seq:
    /* Reverse Gray sequence: 4 -> 5 -> 7 -> 6 -> 2 -> 3 -> 1 -> 9 -> 8 -> 0 */
    d5_rstep 4, 0, hydraDelta4_1_d5
    d5_rstep 5, 1, hydraDelta4_2_d5
    d5_rstep 7, 2, hydraDelta4_1_d5
    d5_rstep 6, 3, hydraDelta4_4_d5
    d5_rstep 2, 4, hydraDelta4_1_d5
    d5_rstep 3, 5, hydraDelta4_2_d5
    d5_rstep 1, 6, hydraDelta4_8_d5
    d5_rstep 9, 7, hydraDelta4_1_d5
    d5_rstep 8, 8, hydraDelta4_8_d5
    d5_rstep 0, 9
    rjmp .Ld5_all_missed

    .irp k,0,1,2,3,4,5,6,7,8,9
    .Ld5_rhit_\k:
        ldi  r24, \k
        rjmp .Ld5_found
    .endr

.Ld5_all_missed:
    pop  r0
    pop  r0
    ldi  r24, 0xFF
    rjmp .Ldecade5_restore

.Ld5_found:
    pop  r26
    pop  r27
    .irp reg,18,19,20,21,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17
        st X+, \reg
    .endr
.Ldecade5_restore:
    .irp reg,17,16,15,14,13,12,11,10,9,8,7,6,5,4,3,2
        pop \reg
    .endr
    pop  r29
    pop  r28
    ret
.size hydraSearchDecade5, .-hydraSearchDecade5

/* Evaluates one 5-digit candidate (r25 = unit digit 0..9).
 * Returns Z=1 only when all 32 bits of A76 match requiredA76, or Z=0 on miss. */
.Leval_d5_candidate:
    ldi  r26, lo8(ducoJob + 340)        /* X = &ducoJob.decade5 */
    ldi  r27, hi8(ducoJob + 340)
    ldi  r30, lo8(ducoJob + 64)         /* Z = &ducoJob.words[16] */
    ldi  r31, hi8(ducoJob + 64)

    /* Load r14Const (r2..5), r13Const (r6..9), a13Base (r10..13), c14Base (r14..17), c13 (r18..21) */
    .irp reg,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21
        ld \reg, X+
    .endr

    /* Hardware 2-cycle MUL Round 11..12 collapse + 1-byte Ch for Round 13 MSB */
    ld   r23, X+                        /* a12Hi (+20) */
    add  r25, r23                       /* h = (a12Hi + u) & 0xFF */
    ld   r22, X+                        /* c13XorD13Hi (+21) */
    and  r22, r25
    ld   r0,  X+                        /* d13Hi (+22) */
    eor  r22, r0
    adiw r26, 1                         /* skip reservedPad (+23) -> X at &r15Const (+24) */
    add  r9,  r22                       /* r6..9 = r13_u */

    ldi  r24, 64
    mul  r25, r24                       /* r0 = (h & 3) << 6, r1 = h >> 2 */
    or   r16, r0
    or   r17, r1                        /* r14..17 = C14(u) */
    ldi  r24, 32
    mul  r25, r24                       /* r0 = (h & 7) << 5, r1 = h >> 3 */
    mov  r24, r0
    add  r10, r1
    clr  r1                             /* Restore __zero_reg__ right before carry chain */
    adc  r11, r1
    adc  r12, r1
    adc  r13, r24                       /* r10..13 = A13(u) */

    /* Round 13 -> Round 14 -> Round 15; X ends directly at &decade5.wkd5[0] (+28) */
    ch_no_k 10, 14, 18, 2
    rot_a_add_e 10, 6
    .irp reg,18,19,20,21
        ld \reg, X+
    .endr

    ch_no_k 6, 10, 14, 18
    rot_a_add_e 6, 2

    ch_no_k 2, 6, 10, 14
    rot_a_add_e 2, 18

    /* Inlined Rounds 16..32 for 5-digit decades */
    round_d5 16, 18, 2, 6,10,14
    round_d5 17, 14,18, 2, 6,10
    round_d5 18, 10,14,18, 2, 6
    round_d5 19,  6,10,14,18, 2
    five_rounds_d5 20
    five_rounds_d5 25
    round_d5 30,  2, 6,10,14,18
    round_d5 31, 18, 2, 6,10,14
    round_d5 32, 14,18, 2, 6,10
    adiw r30, 60

    rcall .Lrounds33_75
    in   r24, _SFR_IO_ADDR(GPIOR0)
    cp   r25, r24
    brne .Leval_d5_ret                  /* Z=0 on 255/256 fast miss */

    rcall .Lfinish_r75
    ldi  r26, lo8(ducoJob + 392)
    ldi  r27, hi8(ducoJob + 392)
    ld   r0, X+
    cp   r18, r0
    .irp i,1,2,3
        ld  r0, X+
        cpc 18+\i, r0
    .endr
.Leval_d5_ret:
    ret

/* Reconstructs full 32-bit Round 74 E75_ready & C76 + completes Round 75 on 1/256 byte-0 matches. */
.Lfinish_r75:
    .rept 3
        mov r0, r9
        lsl r0
        rol r6
        rol r7
        rol r8
        rol r9
    .endr
    add_function 75, 6, 10, 14, 18
    ror2 6

    sbiw r30, 1
    ld   r0, Z+
    add  r18, r0
    .irp i,1,2,3
        ld  r0, Z+
        adc 18+\i, r0
    .endr
    movw r22, r2
    movw r24, r4
    ror2 22
    lsr  r0
    ror  r25
    ror  r24
    ror  r23
    ror  r22
    add  r18, r25
    adc  r19, r22
    adc  r20, r23
    adc  r21, r24
    ret

/* Local delta dispatcher for hydraSearchDecadeShort. */
.Lapply_delta_fast:
    ldi  r24, lo8(ducoJob)
    ldi  r25, hi8(ducoJob)
    ldi  r30, lo8(hydraDeltaOffsets)
    ldi  r31, hi8(hydraDeltaOffsets)
    lsl  r22
    add  r30, r22
    adc  r31, r1
    lpm  r0, Z+
    lpm  r31, Z
    mov  r30, r0
    ijmp

/* --------------------------------------------------------------------------
 * Fused 10-nonce Gray decade search for 1..4 digit nonces (0..9999):
 * uint8_t hydraSearchDecadeShort(uint32_t *hitState, uint16_t mode)
 * -------------------------------------------------------------------------- */
.global hydraSearchDecadeShort
.type hydraSearchDecadeShort,@function
hydraSearchDecadeShort:
    push r28
    push r29
    .irp reg,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17
        push \reg
    .endr

    lds  r0, ducoJob + 392
    out  _SFR_IO_ADDR(GPIOR0), r0       /* GPIOR0 = requiredA76[0] */
    out  _SFR_IO_ADDR(GPIOR2), r22      /* GPIOR2 = kernelBase */

    ldi  r30, lo8(.Lgray_fwd)
    tst  r23
    breq 1f
    ldi  r30, lo8(.Lgray_rev)
1:
    out  _SFR_IO_ADDR(GPIOR1), r30      /* GPIOR1 = cur_gray_lo */
    push r30                            /* start_gray_lo */
    push r25                            /* hitState hi */
    push r24                            /* hitState lo */

.Lshort_loop:
    ldi  r26, lo8(ducoJob + 320)        /* &ducoJob.round12Base */
    ldi  r27, hi8(ducoJob + 320)
    ldi  r30, lo8(ducoJob + 40)         /* &ducoJob.words[10] */
    ldi  r31, hi8(ducoJob + 40)
    .irp reg,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21
        ld \reg, X+
    .endr

    ld   r0, Z+
    add  r18, r0
    .irp i,1,2,3
        ld  r0, Z+
        adc 18+\i, r0
    .endr
    adiw r30, 4                         /* Z = &ducoJob.words[12] */

    ch_no_k 18, 2, 6, 10
    rot_a_add_e 18, 14

    round 12, 14,18, 2, 6,10
    round 13, 10,14,18, 2, 6
    round 14,  6,10,14,18, 2
    round 15,  2, 6,10,14,18

    rcall .Lrounds16_32_short

    in   r24, _SFR_IO_ADDR(GPIOR0)
    cp   r25, r24
    breq .Lshort_byte0_match

.Lshort_next:
    in   r30, _SFR_IO_ADDR(GPIOR1)
    ldi  r31, hi8(.Lgray_tables)
    adiw r30, 1
    lpm  r22, Z+
    cpi  r22, 0xFF
    breq .Lshort_missed
    out  _SFR_IO_ADDR(GPIOR1), r30
    in   r0, _SFR_IO_ADDR(GPIOR2)
    add  r22, r0
    rcall .Lapply_delta_fast
    rjmp .Lshort_loop

.Lshort_byte0_match:
    rcall .Lfinish_r75
    ldi  r26, lo8(ducoJob + 392)
    ldi  r27, hi8(ducoJob + 392)
    ld   r0, X+
    cp   r18, r0
    .irp i,1,2,3
        ld  r0, X+
        cpc 18+\i, r0
    .endr
    brne .Lshort_next

    pop  r26
    pop  r27
    .irp reg,18,19,20,21,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17
        st X+, \reg
    .endr
    in   r24, _SFR_IO_ADDR(GPIOR1)
    pop  r0
    sub  r24, r0
    lsr  r24
    rjmp .Lshort_restore
.Lshort_missed:
    pop  r0
    pop  r0
    pop  r0
    ldi  r24, 0xFF
.Lshort_restore:
    .irp reg,17,16,15,14,13,12,11,10,9,8,7,6,5,4,3,2
        pop \reg
    .endr
    pop  r29
    pop  r28
    ret
.size hydraSearchDecadeShort, .-hydraSearchDecadeShort

/* Standard Rounds 16..32 for 1..4 digit decades and single-nonce checks. */
.Lrounds16_32_short:
    round 16, 18, 2, 6,10,14
    round 17, 14,18, 2, 6,10
    round 18, 10,14,18, 2, 6
    round 19,  6,10,14,18, 2
    five_rounds 20
    five_rounds 25
    round 30,  2, 6,10,14,18
    round 31, 18, 2, 6,10,14
    round 32, 14,18, 2, 6,10
    /* Falls directly into .Lrounds33_75 */

/* Shared unrolled tail Rounds 33..73 + Round 74 8-bit partial cone + Round 75 fast LSB. */
.Lrounds33_75:
    round 33, 10,14,18, 2, 6
    round 34,  6,10,14,18, 2
    .irp first,35,40,45,50,55,60,65
        five_rounds \first
    .endr
    round 70,  2, 6,10,14,18
    round 71, 18, 2, 6,10,14
    round 72, 14,18, 2, 6,10
    round 73, 10,14,18, 2, 6

    /* Round 74 partial 8-bit backward cone:
     * a=r6..9 (A74), b=r10..13 (C75), c=r14..17 (D75), d=r18..21 (untouched E75), e=r2..5 */
    ld   r0, Z+
    add  r2, r0
    .irp i,1,2,3
        ld  r0, Z+
        adc 2+\i, r0
    .endr
    mov  r23, r6
    eor  r23, r10
    eor  r23, r14
    subi r23, lo8(-0xca62c1d6)
    add  r23, r18                       /* r23 = E75_ready[0]; r18..21 kept pure E75 */

    mov  r0, r6
    .rept 3
        lsr r0
        ror r9
        ror r8
        ror r7
        ror r6
    .endr
    add  r2, r9
    adc  r3, r6
    adc  r4, r7
    adc  r5, r8                         /* r2..5 = A75; r6..9 = ROR3(A74) */

    /* Round 75 fast LSB compute -> A76[0] in r25 */
    ld   r0, Z+
    mov  r22, r2
    mov  r25, r5
    lsr  r22
    ror  r25
    lsr  r22
    ror  r25
    lsr  r22
    ror  r25
    add  r25, r0
    add  r25, r23
    ret
