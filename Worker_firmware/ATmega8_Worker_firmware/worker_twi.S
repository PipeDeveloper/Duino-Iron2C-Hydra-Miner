/* Ultra-compact avr4 Hardware-TWI Hydra I2C v1 worker runtime for ATmega8 / ATmega8A.
 *
 * Implements the full Hydra I2C v1 slave runtime directly on ATmega8 hardware registers:
 *   - Hardware TWI slave ISR (`TWI_vect`) streaming `Begin/Tail/Start` into `ducoW[0..63]`
 *     and serving 19-byte status packets or 13-byte `GET_DEVICE_INFO` responses.
 *   - `Timer0` (`TCCR0 = clk/64`, `TIMER0_OVF_vect`) 32-bit tick counter for `computeUs`,
 *     `idleMs`, SCL recovery on A5 after 100 ms and the status LED on D13 by default.
 *   - EEPROM address storage at `E2END-1..E2END` (`0x1FE..0x1FF`) with automatic legacy
 *     slot (`1..12`) migration from EEPROM byte `0`.
 *   - Hardware Watchdog Timer (`WDTCR` `WDP2..0 = 111`, ~2.1 s) when `WDT_EN` is enabled.
 */
#include <avr/io.h>
#include "Worker.h"

#if !defined(__AVR_ATmega8__) && !defined(__AVR_ATmega8A__)
#error "Select MiniCore > ATmega8 (ATmega8 / ATmega8A)"
#endif

#define TWI_SCL_BIT     PC5

#define ST_IDLE         0
#define ST_LOADING      1
#define ST_READY        2
#define ST_MINING       3
#define ST_FOUND        4
#define ST_EXHAUSTED    5

#define CMD_BEGIN       1
#define CMD_TAIL        2
#define CMD_START       3
#define CMD_SETADDR     4
#define CMD_GETINFO     5

/* Hardware TWI slave status codes (TWSR & 0xF8) */
#define TW_BUS_ERR      0x00
#define TW_SR_SLA_ACK   0x60
#define TW_SR_DATA_ACK  0x80
#define TW_SR_STOP      0xA0
#define TW_ST_SLA_ACK   0xA8
#define TW_ST_DATA_ACK  0xB8
#define TW_ST_DATA_NACK 0xC0

#define TWCR_ACK        ((1 << TWINT) | (1 << TWEN) | (1 << TWEA) | (1 << TWIE))
#define TWCR_RECOVER    ((1 << TWINT) | (1 << TWSTO) | (1 << TWEN) | (1 << TWEA) | (1 << TWIE))

#define FLG_INFO_PEND_BIT  0
#define FLG_HAVE_TAIL_BIT  1
#define FLG_DELIVERED_BIT  2
#define FLG_HAVE_FIN_BIT   4
#define FLG_TX_INFO_BIT    7

#if F_CPU == 16000000UL
  #define FCPU_HZ     16000000
  #define TICKS_100MS 98
  #define TICKS_150MS 146
#elif F_CPU == 8000000UL
  #define FCPU_HZ     8000000
  #define TICKS_100MS 49
  #define TICKS_150MS 73
#else
  #error "Unsupported F_CPU clock in worker_twi.S; select 16 MHz external or 8 MHz internal"
#endif

#if WORKER_SLOT > 32
  #define FIXED_I2C_ADDR (0x10 + WORKER_SLOT)
#elif WORKER_SLOT > 0
  #define FIXED_I2C_ADDR (0x10 + WORKER_SLOT - 1)
#endif

#define TICKS_PER_MS (FCPU_HZ / 64000)

/* 38-byte `.Lws` runtime block in ATmega8's 1,024-byte SRAM:
 *   Bytes 0..17 map 1:1 to Hydra wire status pkt[0..17].
 *   Byte 18 (`workerState`) is exported globally for mid-hash preemption in SHA-1. */
#define WS_MAGIC      0   /* 0xD8 */
#define WS_VER        1   /* 0x01 */
#define WS_ADDR       2   /* active 7-bit I2C address */
#define WS_TX_STATE   3   /* latched state on SLA+R */
#define WS_JOB_ID     4   /* uint16_t (4..5) */
#define WS_CANDIDATE  6   /* uint16_t (6..7; bytes 8..9 stay 0x0000) */
#define WS_TIMEMETRIC 10  /* uint32_t (10..13) */
#define WS_IDLE_MS    14  /* uint32_t (14..17), whole milliseconds */

#define WS_STATE      18  /* uint8_t (`workerState`) */
#define WS_NEXT_ADDR  19  /* uint8_t */
#define WS_FLAGS      20  /* uint8_t */
#define WS_IO_IDX     21  /* uint8_t */
#define WS_IO_CRC     22  /* uint8_t */
#define WS_RX_CMD     23  /* uint8_t */
#define WS_RX_B1      24  /* uint8_t */
#define WS_STREAM_PTR 25  /* uint8_t */
#define WS_OVF0       26  /* uint8_t */
#define WS_OVF1       27  /* uint8_t */
#define WS_OVF2       28  /* uint8_t */
#define WS_LED_STEPS  29  /* uint8_t */
#define WS_LED_CHG8   30  /* uint8_t */
#define WS_LAST_CLK8  31  /* uint8_t */
#define WS_JOB_LIMIT  32  /* uint16_t (32..33) */
#define WS_STAMP      34  /* uint32_t (34..37), start or end timestamp */
#define WS_TOTAL_LEN  38

.section .bss.workerTwi,"aw",@nobits
.global workerState
.Lws:
    .skip WS_STATE
workerState:
    .skip WS_TOTAL_LEN - WS_STATE

.section .text,"ax",@progbits
    .balign 2

.extern ducoW
.extern hydraPrepareJobAsm
.extern hydraCheckNonceAsm

.Ldevice_info:
    .byte SIGNATURE_0, SIGNATURE_1, SIGNATURE_2
    .byte (FCPU_HZ & 0xFF), ((FCPU_HZ >> 8) & 0xFF), ((FCPU_HZ >> 16) & 0xFF), ((FCPU_HZ >> 24) & 0xFF)
    .byte FW_MAJOR, FW_MINOR, FW_PATCH
    .byte 1, 1

.Lcmd_len:
    .byte 28, 24, 24, 3, 2
    .balign 2

/* --------------------------------------------------------------------------
 * TIMER0_OVF_vect: 24-bit overflow counter (clk/64)
 * -------------------------------------------------------------------------- */
.global TIMER0_OVF_vect
.type TIMER0_OVF_vect,@function
TIMER0_OVF_vect:
    push r24
    in   r24, _SFR_IO_ADDR(SREG)
    push r24
    push r30
    push r31

    ldi  r30, lo8(.Lws + WS_OVF0)
    ldi  r31, hi8(.Lws + WS_OVF0)
1:  ld   r24, Z
    subi r24, lo8(-1)
    st   Z+, r24
    brne 2f
    cpi  r30, lo8(.Lws + WS_OVF2 + 1)
    brne 1b
2:  pop  r31
    pop  r30
    pop  r24
    out  _SFR_IO_ADDR(SREG), r24
    pop  r24
    reti
.size TIMER0_OVF_vect, .-TIMER0_OVF_vect

/* --------------------------------------------------------------------------
 * TWI_vect: zero-buffer hardware TWI slave state machine
 * -------------------------------------------------------------------------- */
.global TWI_vect
.type TWI_vect,@function
TWI_vect:
    push r1
    in   r1, _SFR_IO_ADDR(SREG)
    push r1
    clr  r1
    push r22
    push r23
    push r24
    push r25
    push r30
    push r31

    ldi  r30, lo8(.Lws)
    ldi  r31, hi8(.Lws)
    ldd  r24, Z + WS_OVF0
    std  Z + WS_LAST_CLK8, r24
    ldd  r24, Z + WS_FLAGS

    in   r22, _SFR_IO_ADDR(TWSR)
    andi r22, 0xF8

    cpi  r22, TW_SR_DATA_ACK
    brne 1f
    rjmp .Ltwi_sr_data
1:  cpi  r22, TW_ST_DATA_ACK
    breq .Ltwi_st_data
    cpi  r22, TW_SR_SLA_ACK
    breq .Ltwi_sr_sla
    cpi  r22, TW_SR_STOP
    brne 2f
    rjmp .Ltwi_sr_stop
2:  cpi  r22, TW_ST_SLA_ACK
    breq .Ltwi_st_sla
    cpi  r22, TW_ST_DATA_NACK
    breq .Ltwi_st_nack
    cpi  r22, TW_BUS_ERR
    breq 3f
    rjmp .Ltwi_ack_exit

3:  /* TW_BUS_ERROR (0x00) */
    rcall .Lreset_rx
    ldi  r24, TWCR_RECOVER
    rjmp .Ltwi_out_exit

.Ltwi_sr_sla:
    andi r24, ~(1 << FLG_INFO_PEND_BIT)
    std  Z + WS_FLAGS, r24
    std  Z + WS_IO_IDX, r1
    std  Z + WS_IO_CRC, r1
    std  Z + WS_RX_CMD, r1
    rjmp .Ltwi_ack_exit

.Ltwi_st_sla:
    std  Z + WS_IO_IDX, r1
    std  Z + WS_IO_CRC, r1
    sbrs r24, FLG_INFO_PEND_BIT
    rjmp 1f
    andi r24, ~(1 << FLG_INFO_PEND_BIT)
    ori  r24, (1 << FLG_TX_INFO_BIT)
    rjmp 2f
1:  andi r24, ~(1 << FLG_TX_INFO_BIT)
    ldd  r25, Z + WS_STATE
    std  Z + WS_TX_STATE, r25
2:  std  Z + WS_FLAGS, r24

.Ltwi_st_data:
    ldi  r23, 18
    sbrc r24, FLG_TX_INFO_BIT
    ldi  r23, 12
    ldd  r25, Z + WS_IO_IDX
    cp   r23, r25
    brlo .Ltx_ff
    mov  r22, r25
    inc  r22
    std  Z + WS_IO_IDX, r22
    cp   r25, r23
    ldd  r22, Z + WS_IO_CRC
    breq .Ltx_put

    sbrc r24, FLG_TX_INFO_BIT
    rjmp .Ltx_info_byte
    add  r30, r25
    adc  r31, r1
    ld   r23, Z
    rjmp .Ltx_restore_z

.Ltx_info_byte:
    ldi  r30, lo8(.Ldevice_info)
    ldi  r31, hi8(.Ldevice_info)
    add  r30, r25
    adc  r31, r1
    lpm  r23, Z
.Ltx_restore_z:
    ldi  r30, lo8(.Lws)
    ldi  r31, hi8(.Lws)
    mov  r24, r22
    mov  r25, r23
    rcall .Lcrc_byte
    std  Z + WS_IO_CRC, r24
    mov  r22, r23
    rjmp .Ltx_put

.Ltx_ff:
    subi r23, lo8(-2)
    std  Z + WS_IO_IDX, r23
    ldi  r22, 0xFF
.Ltx_put:
    out  _SFR_IO_ADDR(TWDR), r22
    rjmp .Ltwi_ack_exit

.Ltwi_st_nack:
    sbrc r24, FLG_TX_INFO_BIT
    rjmp .Ltwi_ack_exit
    sbrc r24, FLG_DELIVERED_BIT
    rjmp .Ltwi_ack_exit
    ldd  r25, Z + WS_IO_IDX
    cpi  r25, 19
    brne .Ltwi_ack_exit
    ldd  r25, Z + WS_TX_STATE
    cpi  r25, ST_FOUND
    brne .Ltwi_ack_exit
    ori  r24, (1 << FLG_DELIVERED_BIT)
    std  Z + WS_FLAGS, r24
    ldd  r25, Z + WS_LED_STEPS
    cpi  r25, 60
    brsh .Ltwi_ack_exit
    subi r25, lo8(-2)
    std  Z + WS_LED_STEPS, r25

.Ltwi_ack_exit:
    ldi  r24, TWCR_ACK
.Ltwi_out_exit:
    out  _SFR_IO_ADDR(TWCR), r24
    pop  r31
    pop  r30
    pop  r25
    pop  r24
    pop  r23
    pop  r22
    pop  r1
    out  _SFR_IO_ADDR(SREG), r1
    pop  r1
    reti

.Ltwi_sr_data:
    in   r25, _SFR_IO_ADDR(TWDR)
    mov  r23, r25
    ldd  r24, Z + WS_IO_CRC
    rcall .Lcrc_byte
    std  Z + WS_IO_CRC, r24

    ldd  r22, Z + WS_IO_IDX
    cpi  r22, 30
    brsh 1f
    mov  r24, r22
    inc  r24
    std  Z + WS_IO_IDX, r24
1:  tst  r22
    brne 2f
    std  Z + WS_RX_CMD, r23
    rjmp .Ltwi_ack_exit
2:  cpi  r22, 1
    brne .Lrx_idx_ge2
    std  Z + WS_RX_B1, r23
    rjmp .Ltwi_ack_exit

.Lrx_idx_ge2:
    cpi  r22, 2
    brne .Lrx_stream_data

    ldi  r22, 0x80
    ldd  r24, Z + WS_RX_CMD
    cpi  r24, CMD_SETADDR
    breq .Lrx_exit
    ldd  r25, Z + WS_ADDR
    cpi  r25, 0x30
    breq .Lrx_set_ptr
    ldd  r25, Z + WS_RX_B1
    cpi  r24, CMD_BEGIN
    brne .Lrx_verify_id
    /* Reject a zero ID before touching an active job or a pending result. */
    mov  r24, r25
    or   r24, r23
    breq .Lrx_set_ptr
    std  Z + WS_JOB_ID + 0, r25
    std  Z + WS_JOB_ID + 1, r23
    ldi  r25, ST_LOADING
    std  Z + WS_STATE, r25
    clr  r22
    rjmp .Lrx_set_ptr

.Lrx_verify_id:
    ldd  r24, Z + WS_STATE
    cpi  r24, ST_LOADING
    brne .Lrx_set_ptr
    ldd  r24, Z + WS_JOB_ID + 0
    cp   r25, r24
    brne .Lrx_set_ptr
    ldd  r24, Z + WS_JOB_ID + 1
    cp   r23, r24
    brne .Lrx_set_ptr
    ldd  r24, Z + WS_RX_CMD
    ldi  r22, 24
    cpi  r24, CMD_TAIL
    breq .Lrx_set_ptr
    ldi  r22, 44
    cpi  r24, CMD_START
    breq .Lrx_set_ptr
    ldi  r22, 0x80
.Lrx_set_ptr:
    sbrc r22, 7
    std  Z + WS_RX_CMD, r1
    std  Z + WS_STREAM_PTR, r22
    rjmp .Ltwi_ack_exit

.Lrx_stream_data:
    ldd  r24, Z + WS_STATE
    cpi  r24, ST_LOADING
    brne .Lrx_exit
    ldd  r22, Z + WS_STREAM_PTR
    cpi  r22, 64
    brsh .Lrx_exit
    mov  r24, r22
    inc  r24
    std  Z + WS_STREAM_PTR, r24
    ldi  r30, lo8(ducoW)
    ldi  r31, hi8(ducoW)
    add  r30, r22
    adc  r31, r1
    st   Z, r23
.Lrx_exit:
    rjmp .Ltwi_ack_exit

/* TW_SR_STOP (0xA0): fires on STOP and Repeated-START after Slave Receiver */
.Ltwi_sr_stop:
    ldd  r22, Z + WS_RX_CMD
    std  Z + WS_RX_CMD, r1
    subi r22, 1
    cpi  r22, 5
    brsh .Lfin_abort
    ldd  r23, Z + WS_IO_CRC
    tst  r23
    brne .Lfin_abort

    ldi  r30, lo8(.Lcmd_len)
    ldi  r31, hi8(.Lcmd_len)
    add  r30, r22
    adc  r31, r1
    lpm  r25, Z
    ldi  r30, lo8(.Lws)
    ldi  r31, hi8(.Lws)
    ldd  r23, Z + WS_IO_IDX
    cp   r23, r25
    brne .Lfin_abort

    cpi  r22, CMD_GETINFO - 1
    brne 1f
    ori  r24, (1 << FLG_INFO_PEND_BIT)
    std  Z + WS_FLAGS, r24
    rjmp .Ltwi_ack_exit

1:  cpi  r22, CMD_SETADDR - 1
    brne 2f
    ldd  r25, Z + WS_ADDR
    cpi  r25, 0x30
    brne .Lrx_exit
    ldd  r25, Z + WS_RX_B1
    rcall .Lis_assigned_addr
    brcc .Lrx_exit
    std  Z + WS_NEXT_ADDR, r25
    rjmp .Ltwi_ack_exit

2:  ldd  r25, Z + WS_STATE
    cpi  r25, ST_LOADING
    brne .Lrx_exit
    tst  r22
    brne 3f
    lds  r22, ducoW + 2
    lds  r23, ducoW + 3
    or   r22, r23
    brne .Lfin_abort
    lds  r22, ducoW + 0
    lds  r23, ducoW + 1
    std  Z + WS_JOB_LIMIT + 0, r22
    std  Z + WS_JOB_LIMIT + 1, r23
    subi r22, lo8(65501)
    sbci r23, hi8(65501)
    brsh .Lfin_abort
    andi r24, ~((1 << FLG_HAVE_TAIL_BIT) | (1 << FLG_DELIVERED_BIT))
    std  Z + WS_FLAGS, r24
    rjmp .Ltwi_ack_exit

3:  cpi  r22, CMD_TAIL - 1
    brne 4f
    ori  r24, (1 << FLG_HAVE_TAIL_BIT)
    std  Z + WS_FLAGS, r24
    rjmp .Ltwi_ack_exit

4:  sbrs r24, FLG_HAVE_TAIL_BIT
    rjmp .Ltwi_ack_exit
    ldi  r25, ST_READY
    std  Z + WS_STATE, r25
    rjmp .Ltwi_ack_exit

.Lfin_abort:
    rcall .Lreset_rx
    rjmp .Ltwi_ack_exit
.size TWI_vect, .-TWI_vect

/* --------------------------------------------------------------------------
 * Protocol & Hardware Helpers
 * -------------------------------------------------------------------------- */
/* Called with interrupts masked and Z = .Lws. Only an incomplete upload
 * requires a fresh BEGIN. Keep ready jobs, active jobs and results intact. */
.Lreset_rx:
    std  Z + WS_IO_IDX, r1
    std  Z + WS_IO_CRC, r1
    std  Z + WS_RX_CMD, r1
    std  Z + WS_STREAM_PTR, r1
    ldd  r24, Z + WS_FLAGS
    andi r24, ~((1 << FLG_INFO_PEND_BIT) | (1 << FLG_HAVE_TAIL_BIT) | (1 << FLG_TX_INFO_BIT))
    std  Z + WS_FLAGS, r24
    ldd  r25, Z + WS_STATE
    cpi  r25, ST_LOADING
    brne 1f
    std  Z + WS_STATE, r1
    std  Z + WS_JOB_ID + 0, r1
    std  Z + WS_JOB_ID + 1, r1
1:  ret

.Lenable_twi:
    ldd  r24, Z + WS_ADDR
    lsl  r24
    out  _SFR_IO_ADDR(TWAR), r24
    ldi  r24, TWCR_ACK
    out  _SFR_IO_ADDR(TWCR), r24
    ret

.Lcrc_byte:
    eor  r24, r25
    ldi  r22, 8
1:  lsl  r24
    brcc 2f
    ldi  r25, 0x07
    eor  r24, r25
2:  dec  r22
    brne 1b
    ret

/* Carry = 1 iff r25 in 0x10..0x34 and r25 != 0x30 (preserves r25) */
.Lis_assigned_addr:
    cpi  r25, 0x30
    breq 1f
    mov  r24, r25
    subi r24, 0x10
    cpi  r24, 0x25
    ret
1:  clc
    ret

.Lee_read:
    sbic _SFR_IO_ADDR(EECR), EEWE
    rjmp .Lee_read
    out  _SFR_IO_ADDR(EEARH), r23
    out  _SFR_IO_ADDR(EEARL), r22
    sbi  _SFR_IO_ADDR(EECR), EERE
    in   r24, _SFR_IO_ADDR(EEDR)
    ret

.Lsave_address:
    ldi  r22, lo8(E2END - 1)
    ldi  r23, hi8(E2END - 1)
    mov  r20, r25
    rcall .Lee_upd1
    inc  r22
    mov  r20, r25
    com  r20
.Lee_upd1:
    rcall .Lee_read
    cp   r24, r20
    breq 1f
    cli
    out  _SFR_IO_ADDR(EEDR), r20
    sbi  _SFR_IO_ADDR(EECR), EEMWE
    sbi  _SFR_IO_ADDR(EECR), EEWE
    sei
1:  ret

.Lread_ticks32:
    cli
    in   r22, _SFR_IO_ADDR(TCNT0)
    in   r23, _SFR_IO_ADDR(TIFR)
    sbrc r23, TOV0
    rjmp .Ltick_retry
    ldd  r23, Z + WS_OVF0
    ldd  r24, Z + WS_OVF1
    ldd  r25, Z + WS_OVF2
    sei
    ret
.Ltick_retry:
    /* Let the pending overflow ISR update the high bytes before resampling. */
    sei
    rjmp .Lread_ticks32

/* r22..r25 = sampled ticks minus the last timestamp, modulo 2^32.
 * Keep raw Timer0 samples out of the status packet. */
.Lelapsed_ticks:
    ldd  r0, Z + WS_STAMP + 0
    sub  r22, r0
    ldd  r0, Z + WS_STAMP + 1
    sbc  r23, r0
    ldd  r0, Z + WS_STAMP + 2
    sbc  r24, r0
    ldd  r0, Z + WS_STAMP + 3
    sbc  r25, r0
    ret

/* Unsigned elapsed ticks modulo 2^32. Divide by 125 or 250 with interrupts
 * enabled. Carry after ROL holds the ninth bit of the partial remainder. */
.Lmeasure_idle:
    rcall .Lread_ticks32
    rcall .Lelapsed_ticks
    clr  r18
    ldi  r19, 32
1:  lsl  r22
    rol  r23
    rol  r24
    rol  r25
    rol  r18
    brcs 2f
    cpi  r18, TICKS_PER_MS
    brlo 3f
2:  subi r18, TICKS_PER_MS
    ori  r22, 1
3:  dec  r19
    brne 1b
    ret

/* --------------------------------------------------------------------------
 * void initWorker(void)
 * -------------------------------------------------------------------------- */
.global initWorker
.type initWorker,@function
initWorker:
    cli
#if WDT_EN
    wdr
    in   r24, _SFR_IO_ADDR(MCUCSR)
    andi r24, ~(1 << WDRF)
    out  _SFR_IO_ADDR(MCUCSR), r24
    ldi  r24, (1 << WDCE) | (1 << WDE)
    ldi  r25, (1 << WDE) | (1 << WDP2) | (1 << WDP1) | (1 << WDP0)
    out  _SFR_IO_ADDR(WDTCR), r24
    out  _SFR_IO_ADDR(WDTCR), r25
#endif

    /* Explicitly zero `.Lws` before enabling interrupts or EEPROM writes,
     * since assembly-only builds may omit CRT `__do_clear_bss`. */
    ldi  r30, lo8(.Lws)
    ldi  r31, hi8(.Lws)
    ldi  r24, WS_TOTAL_LEN
0:  st   Z+, r1
    dec  r24
    brne 0b

    ldi  r24, (1 << CS01) | (1 << CS00)
    out  _SFR_IO_ADDR(TCCR0), r24
    out  _SFR_IO_ADDR(TCNT0), r1
    ldi  r24, (1 << TOV0)
    out  _SFR_IO_ADDR(TIFR), r24
    ldi  r24, (1 << TOIE0)
    out  _SFR_IO_ADDR(TIMSK), r24

#if WORKER_SLOT > 0
    ldi  r25, FIXED_I2C_ADDR
    rcall .Lsave_address
#else
    ldi  r22, lo8(E2END - 1)
    ldi  r23, hi8(E2END - 1)
    rcall .Lee_read
    mov  r25, r24
    rcall .Lis_assigned_addr
    brcc 1f
    inc  r22
    rcall .Lee_read
    com  r24
    cp   r24, r25
    breq 3f
1:  /* Legacy slot migration from EEPROM byte 0 (slots 1..12) */
    clr  r22
    clr  r23
    rcall .Lee_read
    mov  r25, r24
    subi r24, 1
    cpi  r24, 12
    brsh 2f
    subi r25, lo8(-(0x10 - 1))
    rcall .Lsave_address
    rjmp 3f
2:  ldi  r25, 0x30
3:
#endif

    ldi  r30, lo8(.Lws)
    ldi  r31, hi8(.Lws)
    ldi  r24, 0xD8
    std  Z + WS_MAGIC, r24
    ldi  r24, 1
    std  Z + WS_VER, r24
    std  Z + WS_ADDR, r25
    ldi  r24, 4
    std  Z + WS_LED_STEPS, r24
    ldi  r24, lo8(-TICKS_150MS)
    std  Z + WS_LED_CHG8, r24

#if LED_ACTIVE_LOW
    sbi  _SFR_IO_ADDR(PORTB), LED_PIN
#else
    cbi  _SFR_IO_ADDR(PORTB), LED_PIN
#endif
    sbi  _SFR_IO_ADDR(DDRB), LED_PIN

    rcall .Lenable_twi
    sei
    ret
.size initWorker, .-initWorker

/* --------------------------------------------------------------------------
 * void serviceWorker(void)
 * -------------------------------------------------------------------------- */
.global serviceWorker
.type serviceWorker,@function
serviceWorker:
#if WDT_EN
    wdr
#endif
    ldi  r30, lo8(.Lws)
    ldi  r31, hi8(.Lws)

    /* 1. Reset TWI if SCL (A5) stays low for about 100 ms without bus progress. */
    cli
    ldd  r19, Z + WS_OVF0
    sbis _SFR_IO_ADDR(PINC), TWI_SCL_BIT
    rjmp 1f
    std  Z + WS_LAST_CLK8, r19
    rjmp 2f
1:  ldd  r24, Z + WS_LAST_CLK8
    mov  r25, r19
    sub  r25, r24
    cpi  r25, TICKS_100MS
    brlo 2f
    out  _SFR_IO_ADDR(TWCR), r1
    rcall .Lreset_rx
    rcall .Lenable_twi
    std  Z + WS_LAST_CLK8, r19
2:  sei

    /* 2. Non-blocking LED blink (100 ms ON / 150 ms OFF) */
    ldd  r22, Z + WS_LED_STEPS
    tst  r22
    breq .Lsvc_addr
    ldd  r24, Z + WS_LED_CHG8
    mov  r25, r19
    sub  r25, r24
    ldi  r23, TICKS_150MS
    sbrc r22, 0
    ldi  r23, TICKS_100MS
    cp   r25, r23
    brlo .Lsvc_addr
    cli
    ldd  r22, Z + WS_LED_STEPS
    dec  r22
    std  Z + WS_LED_STEPS, r22
    sei
#if LED_ACTIVE_LOW
    sbi  _SFR_IO_ADDR(PORTB), LED_PIN
    sbrc r22, 0
    cbi  _SFR_IO_ADDR(PORTB), LED_PIN
#else
    cbi  _SFR_IO_ADDR(PORTB), LED_PIN
    sbrc r22, 0
    sbi  _SFR_IO_ADDR(PORTB), LED_PIN
#endif
    std  Z + WS_LED_CHG8, r19

.Lsvc_addr:
    ldd  r25, Z + WS_NEXT_ADDR
    tst  r25
    breq .Lsvc_ready
    rcall .Lsave_address
    cli
    std  Z + WS_ADDR, r25
    std  Z + WS_NEXT_ADDR, r1
    rcall .Lenable_twi
    sei

.Lsvc_ready:
    ldd  r24, Z + WS_STATE
    cpi  r24, ST_READY
    brne .Lsvc_mine
    /* First job has no preceding idle interval. Recheck state after the
     * conversion, then commit the four status bytes in one critical section. */
    clr  r22
    clr  r23
    movw r24, r22
    ldd  r18, Z + WS_FLAGS
    sbrc r18, FLG_HAVE_FIN_BIT
    rcall .Lmeasure_idle
    cli
    ldd  r18, Z + WS_STATE
    cpi  r18, ST_READY
    breq 5f
    sei
    ret
5:  ldd  r18, Z + WS_FLAGS
    andi r18, ~(1 << FLG_HAVE_FIN_BIT)
    std  Z + WS_FLAGS, r18
    std  Z + WS_IDLE_MS + 0, r22
    std  Z + WS_IDLE_MS + 1, r23
    std  Z + WS_IDLE_MS + 2, r24
    std  Z + WS_IDLE_MS + 3, r25
    std  Z + WS_CANDIDATE + 0, r1
    std  Z + WS_CANDIDATE + 1, r1
    ldi  r24, ST_MINING
    std  Z + WS_STATE, r24
    sei

    rcall .Lread_ticks32
    std  Z + WS_STAMP + 0, r22
    std  Z + WS_STAMP + 1, r23
    std  Z + WS_STAMP + 2, r24
    std  Z + WS_STAMP + 3, r25

    ldi  r26, lo8(ducoW)
    ldi  r27, hi8(ducoW)
    ldi  r30, lo8(ducoW + 4)
    ldi  r31, hi8(ducoW + 4)
    ldi  r18, 60
7:  ld   r0, Z+
    st   X+, r0
    dec  r18
    brne 7b
    rjmp hydraPrepareJobAsm

.Lsvc_mine:
    cpi  r24, ST_MINING
    breq 8f
    ret
8:  ldd  r24, Z + WS_CANDIDATE + 0
    ldd  r25, Z + WS_CANDIDATE + 1
    rcall hydraCheckNonceAsm

    ldi  r30, lo8(.Lws)
    ldi  r31, hi8(.Lws)
    ldd  r18, Z + WS_STATE
    cpi  r18, ST_MINING
    breq 9f
    ret
9:  clt
    tst  r24
    breq 1f
    set
    rjmp .Lsvc_done
1:  ldd  r24, Z + WS_CANDIDATE + 0
    ldd  r25, Z + WS_CANDIDATE + 1
    ldd  r18, Z + WS_JOB_LIMIT + 0
    ldd  r19, Z + WS_JOB_LIMIT + 1
    cp   r24, r18
    cpc  r25, r19
    breq .Lsvc_done
    subi r24, lo8(-1)
    sbci r25, hi8(-1)
    std  Z + WS_CANDIDATE + 0, r24
    std  Z + WS_CANDIDATE + 1, r25
    ret

.Lsvc_done:
    rcall .Lread_ticks32
    movw r18, r22
    movw r20, r24
    rcall .Lelapsed_ticks

#if F_CPU == 8000000UL
    ldi  r26, 3
#else
    ldi  r26, 2
#endif
3:  lsl  r22
    rol  r23
    rol  r24
    rol  r25
    dec  r26
    brne 3b

    cli
    ldd  r26, Z + WS_STATE
    cpi  r26, ST_MINING
    brne 5f
    std  Z + WS_STAMP + 0, r18
    std  Z + WS_STAMP + 1, r19
    std  Z + WS_STAMP + 2, r20
    std  Z + WS_STAMP + 3, r21
    std  Z + WS_TIMEMETRIC + 0, r22
    std  Z + WS_TIMEMETRIC + 1, r23
    std  Z + WS_TIMEMETRIC + 2, r24
    std  Z + WS_TIMEMETRIC + 3, r25
    ldd  r18, Z + WS_FLAGS
    ori  r18, (1 << FLG_HAVE_FIN_BIT)
    std  Z + WS_FLAGS, r18
    ldi  r18, ST_EXHAUSTED
    brtc 6f
    ldi  r18, ST_FOUND
6:  std  Z + WS_STATE, r18
5:  sei
    ret
.size serviceWorker, .-serviceWorker

.global main
.type main,@function
main:
    clr  r1
    out  _SFR_IO_ADDR(SREG), r1
    ldi  r24, lo8(RAMEND)
    out  _SFR_IO_ADDR(SPL), r24
    ldi  r24, hi8(RAMEND)
    out  _SFR_IO_ADDR(SPH), r24
    rcall initWorker
1:  rcall serviceWorker
    rjmp 1b
.size main, .-main
