/* Changes to a single decimal digit produce predictable XOR differences in
 * W10..W75. Generate the nonzero byte updates at assembly time so the MCU
 * spends no cycles reading a mask table or updating unaffected bytes. */
.section .text.hydraApplyScheduleDelta,"ax",@progbits

.global hydraApplyScheduleDelta
.type hydraApplyScheduleDelta,@function
hydraApplyScheduleDelta:
    /* AVR-GCC: r25:r24 = W0, r22 = 5 * digit position + difference index. */
    ldi r30, lo8(.Loffsets)
    ldi r31, hi8(.Loffsets)
    lsl r22
    add r30, r22
    adc r31, r1
    lpm r0, Z+
    lpm r31, Z
    mov r30, r0
    /* One-bit masks account for many updates. Other masks use r25 once
     * each kernel has copied the word pointer to Z. */
    .irp bit,0,1,2,3,4,5
        ldi 18+\bit, (1<<\bit)
    .endr
    ldi r26, 64
    ldi r27, 128
    ijmp
.size hydraApplyScheduleDelta, .-hydraApplyScheduleDelta

.Loffsets:
    .irp pos,0,1,2,3,4
        .irp delta,1,3,7,15,9
            .word pm(.Ldigit\pos\()_\delta)
        .endr
    .endr

.macro patch_byte disp, mask
    .if (\mask) != 0
        ldd r0, Z+(\disp)
        .if (\mask) == 255
            com r0
        .elseif ((\mask) & ((\mask)-1)) == 0
            .irp bit,0,1,2,3,4,5,6,7
                .if (\mask) == (1<<\bit)
                    .if \bit < 6
                        eor r0, 18+\bit
                    .else
                        eor r0, 20+\bit
                    .endif
                .endif
            .endr
        .else
            ldi r25, \mask
            eor r0, r25
        .endif
        std Z+(\disp), r0
    .endif
.endm

.macro digit_kernel pos, delta
.Ldigit\pos\()_\delta:
    movw r30, r24
    /* This 16-word window and all loop counters below exist only in GAS. */
    .irp n,0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15
        .set .Lw\n, 0
    .endr
    .if \pos < 4
        .set .Lw10, (\delta << (8 * (3-\pos)))
    .else
        .set .Lw11, (\delta << 24)
    .endif
    .set .Lt, 0
    .rept 76
        .if .Lt >= 10
            .if (.Lt & 15) == 0
                subi r30, lo8(-64)
                sbci r31, hi8(-64)
            .endif
            .irp byte,0,1,2,3
                patch_byte (4*(.Lt&15)+\byte), ((.Lw0>>(8*\byte))&255)
            .endr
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
    .irp delta,1,3,7,15,9
        digit_kernel \pos, \delta
    .endr
.endr
