/* SHA-1 compression for the ATmega168 family DUCO-S1A search.
 * Input: 16 schedule words (job seeds and nonce suffix), state after round 9.
 * Output: A..E after round 75. C++ checks the filter and completes a full
 * digest comparison. All round numbers here are zero-based.
 */
#include <avr/io.h>

.section .text.hydraSha1Rounds10To75,"ax",@progbits

/* A word occupies four successive registers, least significant byte first.
 * Round arguments rotate through five such groups; only B and E change.
 * Z addresses the 64-byte schedule. MUL writes r1:r0; r22..r25 are scratch.
 * Interrupts stay enabled. The AVR interrupt ABI preserves r1 and SREG. */
.macro round t, phase, k, a, b, c, d, e
    .if (\t) >= 16 && (((\t) & 15) == 0)
        .if (\t) == 16
            call .LexpandFirstBlock
        .elseif (\t) == 64
            call .Lexpand12
        .else
            call .Lexpand16
        .endif
    .endif

    .ifc \phase,choose
        movw r22, \c
        movw r24, \c+2
    .else
        movw r22, \b
        movw r24, \b+2
    .endif
    .irp i,0,1,2,3
        .ifc \phase,choose
            eor  22+\i, \d+\i
            and  22+\i, \b+\i
            eor  22+\i, \d+\i
        .endif
        .ifc \phase,parity
            eor  22+\i, \c+\i
            eor  22+\i, \d+\i
        .endif
        .ifc \phase,majority
            eor  22+\i, \c+\i
            and  22+\i, \d+\i
            mov  r0, \b+\i
            and  r0, \c+\i
            or   22+\i, r0
        .endif
    .endr

    /* E += f(B,C,D) + K + W[t]. LDD preserves the carry between bytes. */
    subi r22, lo8(-(\k))
    sbci r23, hi8(-(\k))
    sbci r24, hlo8(-(\k))
    sbci r25, hhi8(-(\k))
    add  \e,   r22
    adc  \e+1, r23
    adc  \e+2, r24
    adc  \e+3, r25

    .if (\t) < 12 || (\t) > 14
    .irp i,0,1,2,3
        ldd  r0, Z+(4*((\t)&15)+\i)
        .if \i == 0
            add \e, r0
        .else
            adc \e+\i, r0
        .endif
    .endr
    .endif

    /* Multiplication by 32 produces the two pieces of each rotated byte.
     * Merge the high bits of A3 back into the low byte of the result. */
    mul  \a, r26
    movw r22, r0
    mul  \a+1, r26
    or   r23, r0
    mov  r24, r1
    mul  \a+2, r26
    or   r24, r0
    mov  r25, r1
    mul  \a+3, r26
    or   r25, r0
    or   r22, r1
    add \e,   r22
    adc \e+1, r23
    adc \e+2, r24
    adc \e+3, r25

    /* The next round's C is ROR2(B). */
    mov r0, \b
    .rept 2
        lsr r0
        ror \b+3
        ror \b+2
        ror \b+1
        ror \b
    .endr
.endm

.macro five_rounds first, phase, k
    round \first,   \phase, \k,  2, 6,10,14,18
    round \first+1, \phase, \k, 18, 2, 6,10,14
    round \first+2, \phase, \k, 14,18, 2, 6,10
    round \first+3, \phase, \k, 10,14,18, 2, 6
    round \first+4, \phase, \k,  6,10,14,18, 2
.endm

.global hydraSha1Rounds10To75
.type hydraSha1Rounds10To75,@function
hydraSha1Rounds10To75:
    /* AVR-GCC ABI: ring r25:r24, prefixState r23:r22, outState r21:r20. */
    .irp reg,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17
        push \reg
    .endr
    push r20
    push r21
    movw r30, r24
    movw r26, r22
    .irp reg,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21
        ld \reg, X+
    .endr

    ldi r26, 32
    clr r27              /* Zero for schedule rotations while MUL uses r1. */
    five_rounds 10, choose,   0x5a827999
    five_rounds 15, choose,   0x5a827999
    five_rounds 20, parity,   0x6ed9eba1
    five_rounds 25, parity,   0x6ed9eba1
    five_rounds 30, parity,   0x6ed9eba1
    five_rounds 35, parity,   0x6ed9eba1
    five_rounds 40, majority, 0x8f1bbcdc
    five_rounds 45, majority, 0x8f1bbcdc
    five_rounds 50, majority, 0x8f1bbcdc
    five_rounds 55, majority, 0x8f1bbcdc
    five_rounds 60, parity,   0xca62c1d6
    five_rounds 65, parity,   0xca62c1d6
    five_rounds 70, parity,   0xca62c1d6
    round       75, parity,   0xca62c1d6, 2,6,10,14,18

    clr r1               /* Restore the zero register required by AVR-GCC. */
    pop r27
    pop r26
    .irp reg,18,19,20,21,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17
        st X+, \reg
    .endr
    .irp reg,17,16,15,14,13,12,11,10,9,8,7,6,5,4,3,2
        pop \reg
    .endr
    ret
.size hydraSha1Rounds10To75, .-hydraSha1Rounds10To75

/* W[t] = ROL1(W[t-3] ^ W[t-8] ^ W[t-14] ^ W[t-16]).
 * Expand in place, in order, while all five SHA-1 state words stay live. */
.macro expand_from slot, first, rest:vararg
    .irp i,0,1,2,3
        ldd 22+\i, Z+(4*(\first)+\i)
        .irp source,\rest
            ldd r0, Z+(4*(\source)+\i)
            eor 22+\i, r0
        .endr
    .endr
    lsl r22
    rol r23
    rol r24
    rol r25
    adc r22, r27
    .irp i,0,1,2,3
        std Z+(4*(\slot)+\i), 22+\i
    .endr
.endm

.Lexpand16:
    rcall .Lexpand12
    .irp slot,12,13,14,15
        expand_from \slot, \slot, ((\slot+13)&15), ((\slot+8)&15), ((\slot+2)&15)
    .endr
    ret
.Lexpand12:
    .irp slot,0,1,2,3,4,5,6,7,8,9,10,11
        expand_from \slot, \slot, ((\slot+13)&15), ((\slot+8)&15), ((\slot+2)&15)
    .endr
    ret

/* The first expansion has fixed prefix terms cached by prepareHash.
 * Slots 0, 1 and 4 already contain W16, W17 and W20. W12..W14 are zero. */
.LexpandFirstBlock:
    expand_from  2,  2, 15, 10
    expand_from  3,  3, 11
    expand_from  5,  5, 2
    expand_from  6,  6, 3
    expand_from  7,  7, 15
    expand_from  8,  8, 5, 10
    expand_from  9,  9, 6, 11
    expand_from 10, 10, 7, 2
    expand_from 11, 11, 8, 3
    expand_from 12,  9, 4
    expand_from 13, 10, 5, 15
    expand_from 14, 11, 6, 0
    expand_from 15, 12, 7, 1, 15
    ret
