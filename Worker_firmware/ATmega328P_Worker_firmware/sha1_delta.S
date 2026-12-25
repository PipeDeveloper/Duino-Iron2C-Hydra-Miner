/* Precomputed SHA-1 schedule XOR single-bit Gray basis kernels {1, 2, 4, 8} for ATmega328P (AVR5e).
 * - Replaces 25 multi-bit kernels with 20 single-bit Gray basis kernels (~5.5 KB smaller).
 * - Preloads the 13 highest-frequency masks per family into high registers (r16..r24, r26..r29).
 * - Exports direct fast entry points hydraDelta4_{1,2,4,8}_d5 for 5-digit decades that skip
 *   dead W11[3] and t=16 pointer setup, loading Z = ducoJob + 64 (&words[16]) directly.
 */
.extern ducoJob

.section .text.hydraApplyScheduleDelta,"ax",@progbits

.global hydraApplyScheduleDelta
.type hydraApplyScheduleDelta,@function
hydraApplyScheduleDelta:
    /* AVR-GCC C wrapper: r25:r24 = W0, r22 = 4 * digit pos + bit index (0..3). */
    push r16
    push r17
    push r28
    push r29
    rcall hydraApplyScheduleDeltaAllSaved
    pop  r29
    pop  r28
    pop  r17
    pop  r16
    ret
.size hydraApplyScheduleDelta, .-hydraApplyScheduleDelta

.global hydraApplyScheduleDeltaAllSaved
.type hydraApplyScheduleDeltaAllSaved,@function
hydraApplyScheduleDeltaAllSaved:
    /* Caller guarantees r16, r17, r28, r29 are already saved. */
    ldi r30, lo8(hydraDeltaOffsets)
    ldi r31, hi8(hydraDeltaOffsets)
    lsl r22
    add r30, r22
    adc r31, r1
    lpm r0, Z+
    lpm r31, Z
    mov r30, r0
    ijmp
.size hydraApplyScheduleDeltaAllSaved, .-hydraApplyScheduleDeltaAllSaved

    .balign 2
.global hydraDeltaOffsets
hydraDeltaOffsets:
    .irp pos,0,1,2,3,4
        .irp delta,1,2,4,8
            .word pm(.Ldigit\pos\()_\delta)
        .endr
    .endr

.macro load_delta_masks delta
    .if (\delta) == 1
        .set .Lm0,  0x10
        .set .Lm1,  0x01
        .set .Lm2,  0x50
        .set .Lm3,  0x40
        .set .Lm4,  0x02
        .set .Lm5,  0x04
        .set .Lm6,  0x0a
        .set .Lm7,  0x06
        .set .Lm8,  0x08
        .set .Lm9,  0x88
        .set .Lm10, 0x11
        .set .Lm11, 0x14
        .set .Lm12, 0x64
    .elseif (\delta) == 2
        .set .Lm0,  0x20
        .set .Lm1,  0x02
        .set .Lm2,  0x01
        .set .Lm3,  0x80
        .set .Lm4,  0xa0
        .set .Lm5,  0x10
        .set .Lm6,  0x08
        .set .Lm7,  0x14
        .set .Lm8,  0x0c
        .set .Lm9,  0x22
        .set .Lm10, 0x28
        .set .Lm11, 0x50
        .set .Lm12, 0xc8
    .elseif (\delta) == 4
        .set .Lm0,  0x40
        .set .Lm1,  0x04
        .set .Lm2,  0x01
        .set .Lm3,  0x20
        .set .Lm4,  0x02
        .set .Lm5,  0xa0
        .set .Lm6,  0x28
        .set .Lm7,  0x50
        .set .Lm8,  0x10
        .set .Lm9,  0x90
        .set .Lm10, 0x05
        .set .Lm11, 0x0a
        .set .Lm12, 0x70
    .else
        .set .Lm0,  0x80
        .set .Lm1,  0x40
        .set .Lm2,  0x08
        .set .Lm3,  0x20
        .set .Lm4,  0x02
        .set .Lm5,  0x50
        .set .Lm6,  0x04
        .set .Lm7,  0xa0
        .set .Lm8,  0x01
        .set .Lm9,  0x05
        .set .Lm10, 0x03
        .set .Lm11, 0x0a
        .set .Lm12, 0x14
    .endif
    ldi r18, .Lm0
    ldi r19, .Lm1
    ldi r20, .Lm2
    ldi r21, .Lm3
    ldi r22, .Lm4
    ldi r23, .Lm5
    ldi r24, .Lm6
    ldi r26, .Lm7
    ldi r27, .Lm8
    ldi r28, .Lm9
    ldi r29, .Lm10
    ldi r16, .Lm11
    ldi r17, .Lm12
    .set .Lcur_r25, 0
.endm

.macro patch_byte disp, mask
    .if (\mask) != 0
        ldd r0, Z+(\disp)
        .if (\mask) == 255
            com r0
        .elseif (\mask) == .Lm0
            eor r0, r18
        .elseif (\mask) == .Lm1
            eor r0, r19
        .elseif (\mask) == .Lm2
            eor r0, r20
        .elseif (\mask) == .Lm3
            eor r0, r21
        .elseif (\mask) == .Lm4
            eor r0, r22
        .elseif (\mask) == .Lm5
            eor r0, r23
        .elseif (\mask) == .Lm6
            eor r0, r24
        .elseif (\mask) == .Lm7
            eor r0, r26
        .elseif (\mask) == .Lm8
            eor r0, r27
        .elseif (\mask) == .Lm9
            eor r0, r28
        .elseif (\mask) == .Lm10
            eor r0, r29
        .elseif (\mask) == .Lm11
            eor r0, r16
        .elseif (\mask) == .Lm12
            eor r0, r17
        .else
            .if (\mask) != .Lcur_r25
                ldi r25, (\mask)
                .set .Lcur_r25, (\mask)
            .endif
            eor r0, r25
        .endif
        std Z+(\disp), r0
    .endif
.endm

.macro digit_kernel pos, delta
    .if \pos == 4
        .global hydraDelta4_\delta\()_d5
    hydraDelta4_\delta\()_d5:
        ldi r30, lo8(ducoJob + 64)
        ldi r31, hi8(ducoJob + 64)
        rjmp .Ldigit4_\delta\()_from16
    .endif
.Ldigit\pos\()_\delta:
    movw r30, r24
    .irp n,0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15
        .set .Lw\n, 0
    .endr
    .if \pos < 4
        .set .Lw10, (\delta << (8 * (3-\pos)))
        load_delta_masks \delta
    .else
        .set .Lw11, (\delta << 24)
        /* Patch W11[3] for C/short callers before sharing W16..W75 with hydraDelta4_*_d5. */
        ldd r0, Z+47
        ldi r25, \delta
        eor r0, r25
        std Z+47, r0
        subi r30, lo8(-64)
        sbci r31, hi8(-64)
    .Ldigit4_\delta\()_from16:
        load_delta_masks \delta
    .endif
    .set .Lt, 0
    .rept 76
        .if \pos < 4
            .if .Lt >= 10
                .if (.Lt & 15) == 0
                    subi r30, lo8(-64)
                    sbci r31, hi8(-64)
                .endif
                .irp byte,0,1,2,3
                    patch_byte (4*(.Lt&15)+\byte), ((.Lw0>>(8*\byte))&255)
                .endr
            .endif
        .else
            .if .Lt >= 16
                .if .Lt > 16 && ((.Lt & 15) == 0)
                    subi r30, lo8(-64)
                    sbci r31, hi8(-64)
                .endif
                .irp byte,0,1,2,3
                    patch_byte (4*(.Lt&15)+\byte), ((.Lw0>>(8*\byte))&255)
                .endr
            .endif
        .endif
        .set .Lnext, .Lw13 ^ .Lw8 ^ .Lw2 ^ .Lw0
        .set .Lw0, .Lw1
        .set .Lw1, .Lw2
        .set .Lw2, .Lw3
        .set .Lw3, .Lw4
        .set .Lw4, .Lw5
        .set .Lw5, .Lw6
        .set .Lw6, .Lw7
        .set .Lw7, .Lw8
        .set .Lw8, .Lw9
        .set .Lw9, .Lw10
        .set .Lw10, .Lw11
        .set .Lw11, .Lw12
        .set .Lw12, .Lw13
        .set .Lw13, .Lw14
        .set .Lw14, .Lw15
        .set .Lw15, ((.Lnext << 1) | (.Lnext >> 31)) & 0xffffffff
        .set .Lt, .Lt + 1
    .endr
    ret
.endm

.irp pos,0,1,2,3,4
    .irp delta,1,2,4,8
        digit_kernel \pos, \delta
    .endr
.endr
