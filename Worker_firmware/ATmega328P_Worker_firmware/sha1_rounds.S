/* SHA-1 compression for the ATmega328P DUCO-S1A search.
 * Input: expanded W10..W75, prepared round-10 state, output and A76 filter.
 * Output: true and A..E after round 75 on filter hits. C++ completes a full
 * digest comparison. All round numbers here are zero-based.
 */
#include <avr/io.h>

.section .text.hydraSha1PassesFilter,"ax",@progbits

/* Each of the five SHA-1 words occupies four consecutive registers, least
 * significant byte first. The caller's working-state buffer is written only
 * after round 75. Z advances through W10..W75. */
.macro add_function t, b, c, d, accum
    .if (\t) < 20
        movw r22, \c
        movw r24, \c+2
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
            eor 22+\i, \c+\i
            and 22+\i, \d+\i
            mov r0, \b+\i
            and r0, \c+\i
            or  22+\i, r0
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
    subi r22, lo8(-.Lk)
    sbci r23, hi8(-.Lk)
    sbci r24, hlo8(-.Lk)
    sbci r25, hhi8(-.Lk)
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

.macro round t, a, b, c, d, e
    /* Entry: E already includes this round's Boolean term and K.
     * B holds next round's C (ROR2 of current B). Use current A and C
     * with that word to form the next Boolean term before overwriting A. */
    .if (\t) < 12 || (\t) > 14
        ld r0, Z+
        add \e, r0
        .irp i,1,2,3
            ld r0, Z+
            adc \e+\i, r0
        .endr
    .elseif (\t) == 12
        adiw r30, 12       /* W12..W14 contain zero padding. */
    .endif

    .if (\t) < 75
        add_function (\t+1), \a, \b, \c, \d
        ror2 \a
        movw r22, \a
        movw r24, \a+2
    .else
        /* The caller needs the unrotated B76 when the early filter passes. */
        movw r22, \a
        movw r24, \a+2
        ror2 22
    .endif
    /* ROL5(old A) = ROL8(ROR3(old A)). Share its first two rotations
     * with next round's B and implement ROL8 by choosing the add operands. */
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

.macro five_rounds first
    round \first,    2, 6,10,14,18
    round \first+1, 18, 2, 6,10,14
    round \first+2, 14,18, 2, 6,10
    round \first+3, 10,14,18, 2, 6
    round \first+4,  6,10,14,18, 2
.endm

.global hydraSha1PassesFilter
.type hydraSha1PassesFilter,@function
hydraSha1PassesFilter:
    /* AVR-GCC ABI: W10 r25:r24, round10State r23:r22, hitState r21:r20,
     * requiredA76 r19:r18. Return a bool in r24. */
    push r28
    push r29
    movw r28, r18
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

    .irp first,10,15,20,25,30,35,40,45,50,55,60,65,70
        five_rounds \first
    .endr
    round 75, 2,6,10,14,18

    pop r27
    pop r26
    ld  r0, Y
    cp  r18, r0
    .irp i,1,2,3
        ldd r0, Y+\i
        cpc 18+\i, r0
    .endr
    brne .Lmiss
    .irp reg,18,19,20,21,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17
        st X+, \reg
    .endr
    ldi r24, 1
    rjmp .Lreturn
.Lmiss:
    clr r24
.Lreturn:
    .irp reg,17,16,15,14,13,12,11,10,9,8,7,6,5,4,3,2
        pop \reg
    .endr
    pop r29
    pop r28
    ret
.size hydraSha1PassesFilter, .-hydraSha1PassesFilter

