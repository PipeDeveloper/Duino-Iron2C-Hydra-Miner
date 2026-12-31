/* Hydra I2C v1 hardware slave and bare-metal runtime, ATmega328 family.
 *
 * Dedicated I/O register ownership:
 *   GPIOR0 (0x1E) : active worker state (ST_IDLE..ST_EXHAUSTED).
 *   GPIOR1 (0x2A) : active 7-bit I2C slave address (0x10..0x2F, 0x31..0x34, or 0x30).
 *   GPIOR2 (0x2B) : pending 7-bit I2C address latched by CMD_SETADDR (0 when none).
 *   Timer1        : free-running at F_CPU/64; extended to 40 bits by TIMER1_OVF_vect.
 *   Timer0        : stopped (TCCR0A = 0, TCCR0B = 0, TIMSK0 = 0); registers partitioned as:
 *     TCNT0 (0x26) : private to duco_hash_mega328.S (live decimal unit digit u, 0..9).
 *     OCR0A (0x27) : private to HYDRA_TWI_VECTOR (running wire CRC-8 residue).
 *     OCR0B (0x28) : private to duco_hash_mega328.S (bits 0..2 = decimal suffix length L
 *                    in 1..5; bit 7 = carry-free decade fast-path flag).
 *
 * This file defines the strong main() entry point, overriding the Arduino core main()
 * so init() never starts Timer0 and the foreground loop runs directly under the
 * private assembly register convention. The 328PB uses TWI0 on PC4/PC5 (TWI1 unused). */
#include <avr/io.h>
#include "Worker.h"

#if !defined(__AVR_ATmega328__) && !defined(__AVR_ATmega328A__) && \
    !defined(__AVR_ATmega328P__) && !defined(__AVR_ATmega328PA__) && \
    !defined(__AVR_ATmega328PB__)
#error "Select the ATmega328 family, Uno R3 or classic Nano"
#endif
#if !defined(SIGNATURE_0) || !defined(SIGNATURE_1) || !defined(SIGNATURE_2)
#error "Missing MCU signature bytes"
#endif

#if defined(__AVR_ATmega328PB__)
  #define HYDRA_TWI_VECTOR TWI0_vect
  #define HYDRA_TWSR TWSR0
  #define HYDRA_TWAR TWAR0
  #define HYDRA_TWAMR TWAMR0
  #define HYDRA_TWDR TWDR0
  #define HYDRA_TWCR TWCR0
  #define HYDRA_PRR PRR0
  #define HYDRA_PRSPI PRSPI0
#else
  #define HYDRA_TWI_VECTOR TWI_vect
  #define HYDRA_TWSR TWSR
  #define HYDRA_TWAR TWAR
  #define HYDRA_TWAMR TWAMR
  #define HYDRA_TWDR TWDR
  #define HYDRA_TWCR TWCR
  #define HYDRA_PRR PRR
  #define HYDRA_PRSPI PRSPI
#endif

#define TWI_SDA_BIT 4
#define TWI_SCL_BIT 5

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
#define FLG_TWI_PROG_BIT   3
#define FLG_HAVE_FIN_BIT   4
#define FLG_CRC_VALID_BIT  5
#define FLG_CRC_BUSY_BIT   6
#define FLG_TX_INFO_BIT    7
#define CRC_FLAGS          ((1 << FLG_CRC_VALID_BIT) | (1 << FLG_CRC_BUSY_BIT))

#if F_CPU == 16000000UL
  #define FCPU_HZ     16000000
  #define TICKS_100MS 98
  #define TICKS_150MS 146
  #define UPLOAD_OVF  5
#elif F_CPU == 8000000UL
  #define FCPU_HZ     8000000
  #define TICKS_100MS 49
  #define TICKS_150MS 73
  #define UPLOAD_OVF  3
#else
  #error "Unsupported F_CPU clock in worker_twi.S; select 16 MHz external or 8 MHz internal"
#endif

#if WORKER_SLOT > 32
  #define FIXED_I2C_ADDR (0x10 + WORKER_SLOT)
#elif WORKER_SLOT > 0
  #define FIXED_I2C_ADDR (0x10 + WORKER_SLOT - 1)
#endif
#if defined(FIXED_I2C_ADDR) && (FIXED_I2C_ADDR < 0x10 || FIXED_I2C_ADDR > 0x34 || FIXED_I2C_ADDR == 0x30)
  #error "Computed FIXED_I2C_ADDR falls outside valid Hydra worker slots"
#endif

#define TICKS_PER_MS   (FCPU_HZ / 64000)

/* Only the first 19 bytes are visible on the wire. During SLA+R, the same
 * half-duplex buffer used to receive commands holds a status snapshot. */
#define WS_MAGIC       0
#define WS_VER         1
#define WS_ADDR        2
#define WS_TX_STATE    3
#define WS_JOB_ID      4
#define WS_ANSWER      6
#define WS_COMPUTE_US  10
#define WS_IDLE_MS     14
#define WS_PKT_CRC     18
#define STATUS_LEN     19

#define WS_FLAGS       19
#define WS_IO_IDX      20
#define WS_T1_OVF24    21
#define WS_LED_STEPS   24
#define WS_LED_CHG8    25
#define WS_LAST_CLK8   26
#define WS_JOB_LIMIT   27
#define WS_START_TICKS 29
#define WS_FIN_TICKS   33
#define WS_LOAD_OVF    38
#define WS_STAGE_ID    39       /* zero means no upload in progress */
#define WS_STAGE_LIMIT 41
#define WS_FRAME       43
#define WS_RX_CMD      WS_FRAME
#define WS_RX_B1       (WS_FRAME + 1)
#define WS_RX_B2       (WS_FRAME + 2)
#define WS_RX_DATA     (WS_FRAME + 3)
#define RX_CAPACITY    28
#define WS_ALLOC_LEN   (WS_FRAME + RX_CAPACITY)
#define PART_LEN       20
#define STAGED_LEN     (2 * PART_LEN)
#define READY_LEN      (3 * PART_LEN)

.section .bss.workerTwi,"aw",@nobits
    .balign 4
.Lws:
    .skip WS_ALLOC_LEN
/* BEGIN and TAIL must never overwrite the last committed job. The ISR
 * copies the prefix and START payload into .Lready only after validation.
 * The foreground alone writes the live work buffer. */
.Lpending:
    .skip STAGED_LEN
.Lready:
    .skip READY_LEN

.section .text,"ax",@progbits
    .balign 2

.extern ducoW
.extern hydraPrepareJobAsm
.extern hydraMineBatchAsm

.Ldevice_info:
    .byte SIGNATURE_0, SIGNATURE_1, SIGNATURE_2
    .byte (FCPU_HZ & 0xFF), ((FCPU_HZ >> 8) & 0xFF), ((FCPU_HZ >> 16) & 0xFF), ((FCPU_HZ >> 24) & 0xFF)
    .byte FW_MAJOR, FW_MINOR, FW_PATCH
    .byte 1, 1
    .balign 2

/* --------------------------------------------------------------------------
 * TIMER1_OVF_vect: 24-bit upper overflow counter (clk/64)
 * -------------------------------------------------------------------------- */
.global TIMER1_OVF_vect
.type TIMER1_OVF_vect,@function
TIMER1_OVF_vect:
    push r24
    in   r24, _SFR_IO_ADDR(SREG)
    push r24
    lds  r24, .Lws + WS_T1_OVF24 + 0
    subi r24, lo8(-1)
    sts  .Lws + WS_T1_OVF24 + 0, r24
    brne 1f
    lds  r24, .Lws + WS_T1_OVF24 + 1
    subi r24, lo8(-1)
    sts  .Lws + WS_T1_OVF24 + 1, r24
    brne 1f
    lds  r24, .Lws + WS_T1_OVF24 + 2
    subi r24, lo8(-1)
    sts  .Lws + WS_T1_OVF24 + 2, r24
1:  pop  r24
    out  _SFR_IO_ADDR(SREG), r24
    pop  r24
    reti
.size TIMER1_OVF_vect, .-TIMER1_OVF_vect

/* --------------------------------------------------------------------------
 * HYDRA_TWI_VECTOR: buffered hardware TWI slave ISR (memory-mapped TWI 0xB8..0xBD)
 * -------------------------------------------------------------------------- */
.global HYDRA_TWI_VECTOR
.type HYDRA_TWI_VECTOR,@function
HYDRA_TWI_VECTOR:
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
    ldd  r24, Z + WS_FLAGS
    ori  r24, (1 << FLG_TWI_PROG_BIT)
    std  Z + WS_FLAGS, r24

    lds  r22, _SFR_MEM_ADDR(HYDRA_TWSR)
    andi r22, 0xF8

    cpi  r22, TW_ST_DATA_ACK
    brne 0f
    rjmp .Ltwi_st_data
0:
    cpi  r22, TW_SR_DATA_ACK
    brne 1f
    rjmp .Ltwi_sr_data
1:  cpi  r22, TW_SR_SLA_ACK
    breq .Ltwi_sr_sla
    cpi  r22, TW_SR_STOP
    brne 2f
    rjmp .Ltwi_sr_stop
2:  cpi  r22, TW_ST_SLA_ACK
    breq .Ltwi_st_sla
    cpi  r22, TW_ST_DATA_NACK
    brne 4f
    rjmp .Ltwi_st_nack
4:  cpi  r22, TW_BUS_ERR
    breq 3f
    cpi  r22, 0xF8             /* No relevant state change. */
    breq 5f
    rcall .Lreset_rx           /* Unexpected hardware status. */
5:  rjmp .Ltwi_ack_exit
3:  rcall .Lreset_rx
    ldi  r24, TWCR_RECOVER
    rjmp .Ltwi_out_exit

.Ltwi_sr_sla:
    andi r24, ~((1 << FLG_INFO_PEND_BIT) | (1 << FLG_TX_INFO_BIT))
    std  Z + WS_FLAGS, r24
    std  Z + WS_IO_IDX, r1
    out  _SFR_IO_ADDR(OCR0A), r1
    std  Z + WS_RX_CMD, r1
    rjmp .Ltwi_ack_exit

.Ltwi_st_sla:
    std  Z + WS_IO_IDX, r1
    sbrs r24, FLG_INFO_PEND_BIT
    rjmp 1f
    out  _SFR_IO_ADDR(OCR0A), r1
    andi r24, ~(1 << FLG_INFO_PEND_BIT)
    ori  r24, (1 << FLG_TX_INFO_BIT)
    std  Z + WS_FLAGS, r24
    rjmp .Ltwi_st_info

1:  andi r24, ~(1 << FLG_TX_INFO_BIT)
    push r26
    push r27
    ldd  r22, Z + WS_STAGE_ID
    ldd  r23, Z + WS_STAGE_ID + 1
    or   r22, r23
    breq .Lactive_snapshot
    rjmp .Lloading_snapshot
.Lactive_snapshot:
    sbrc r24, FLG_CRC_VALID_BIT
    rjmp 2f
    /* The main loop may still be computing the CRC when a read starts. */
    push r24
    rcall .Lcalc_ws_crc18
    std  Z + WS_PKT_CRC, r24
    pop  r24
    ori  r24, (1 << FLG_CRC_VALID_BIT)
2:  std  Z + WS_FLAGS, r24
    ldi  r26, lo8(.Lws + WS_FRAME)
    ldi  r27, hi8(.Lws + WS_FRAME)
    ldi  r25, STATUS_LEN
3:  ld   r23, Z+
    st   X+, r23
    dec  r25
    brne 3b
.Lsnapshot_done:
    pop  r27
    pop  r26
    ldi  r30, lo8(.Lws)
    ldi  r31, hi8(.Lws)

.Ltwi_st_data:
    sbrc r24, FLG_TX_INFO_BIT
    rjmp .Ltwi_st_info
    ldd  r25, Z + WS_IO_IDX
    cpi  r25, STATUS_LEN
    brsh .Ltx_status_ff
    mov  r22, r25
    inc  r22
    std  Z + WS_IO_IDX, r22
    add  r30, r25
    adc  r31, r1
    ldd  r22, Z + WS_FRAME
    rjmp .Ltx_put
.Ltx_status_ff:
    ldi  r22, 20
    std  Z + WS_IO_IDX, r22
    ldi  r22, 0xFF
    rjmp .Ltx_put

.Ltwi_st_info:
    ldd  r25, Z + WS_IO_IDX
    cpi  r25, 13
    brsh .Ltx_info_ff
    mov  r22, r25
    inc  r22
    std  Z + WS_IO_IDX, r22
    cpi  r25, 12
    in   r22, _SFR_IO_ADDR(OCR0A)
    breq .Ltx_put
    ldi  r30, lo8(.Ldevice_info)
    ldi  r31, hi8(.Ldevice_info)
    add  r30, r25
    adc  r31, r1
    lpm  r23, Z
    ldi  r30, lo8(.Lws)
    ldi  r31, hi8(.Lws)
    mov  r24, r22
    mov  r25, r23
    rcall .Lcrc_byte
    out  _SFR_IO_ADDR(OCR0A), r24
    mov  r22, r23
    rjmp .Ltx_put
.Ltx_info_ff:
    ldi  r22, 14
    std  Z + WS_IO_IDX, r22
    ldi  r22, 0xFF
.Ltx_put:
    sts  _SFR_MEM_ADDR(HYDRA_TWDR), r22
    rjmp .Ltwi_ack_exit

.Ltwi_st_nack:
    sbrc r24, FLG_TX_INFO_BIT
    rjmp .Ltwi_ack_exit
    sbrc r24, FLG_DELIVERED_BIT
    rjmp .Ltwi_ack_exit
    ldd  r25, Z + WS_IO_IDX
    cpi  r25, STATUS_LEN
    brne .Ltwi_ack_exit
    ldd  r25, Z + WS_FRAME + WS_TX_STATE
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
    sts  _SFR_MEM_ADDR(HYDRA_TWCR), r24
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

/* The wire can report Loading without suspending the active job. This
 * snapshot has its own CRC. A partial upload cannot obscure a final
 * result permanently or signal that it was delivered. */
.Lloading_snapshot:
    std  Z + WS_FLAGS, r24
    ldi  r26, lo8(.Lws + WS_FRAME)
    ldi  r27, hi8(.Lws + WS_FRAME)
    ldd  r25, Z + WS_MAGIC
    st   X+, r25
    ldd  r25, Z + WS_VER
    st   X+, r25
    ldd  r25, Z + WS_ADDR
    st   X+, r25
    ldi  r25, ST_LOADING
    st   X+, r25
    ldd  r25, Z + WS_STAGE_ID
    st   X+, r25
    ldd  r25, Z + WS_STAGE_ID + 1
    st   X+, r25
    ldi  r25, 12
1:  st   X+, r1
    dec  r25
    brne 1b
    sbiw r26, 18
    rcall .Lcalc_packet_crc18
    st   X, r24
    ldd  r24, Z + WS_FLAGS
    rjmp .Lsnapshot_done

.Ltwi_sr_data:
    lds  r25, _SFR_MEM_ADDR(HYDRA_TWDR)
    mov  r23, r25
    in   r24, _SFR_IO_ADDR(OCR0A)
    rcall .Lcrc_byte
    out  _SFR_IO_ADDR(OCR0A), r24
    ldd  r22, Z + WS_IO_IDX
    cpi  r22, RX_CAPACITY
    brlo 1f
    /* Saturate above every legal length, even if the count would wrap. */
    ldi  r22, RX_CAPACITY + 1
    std  Z + WS_IO_IDX, r22
    rjmp .Ltwi_ack_exit
1:  mov  r24, r22
    inc  r24
    std  Z + WS_IO_IDX, r24
    add  r30, r22
    adc  r31, r1
    std  Z + WS_FRAME, r23
    rjmp .Ltwi_ack_exit

/* STOP or repeated START. The ISR has not touched the current job yet.
 * A valid frame, including its CRC byte, has a zero CRC residue. */
.Ltwi_sr_stop:
    ldd  r23, Z + WS_IO_IDX
    tst  r23
    brne 1f
    rjmp .Ltwi_ack_exit         /* Address-only probe. */
1:  in   r22, _SFR_IO_ADDR(OCR0A)
    tst  r22
    brne .Lrx_abort
    ldd  r22, Z + WS_RX_CMD
    cpi  r22, CMD_GETINFO
    brne 2f
    cpi  r23, 2
    brne .Lrx_abort
    ori  r24, (1 << FLG_INFO_PEND_BIT)
    std  Z + WS_FLAGS, r24
    rjmp .Ltwi_ack_exit

2:  in   r25, _SFR_IO_ADDR(GPIOR1)
    cpi  r22, CMD_SETADDR
    brne .Lrx_job
    cpi  r23, 3
    brne .Lrx_abort
    cpi  r25, 0x30
    brne .Lrx_exit
    ldd  r25, Z + WS_RX_B1
    rcall .Lis_assigned_addr
    brcc .Lrx_exit
    out  _SFR_IO_ADDR(GPIOR2), r25
    rjmp .Ltwi_ack_exit

.Lrx_abort:
    rcall .Lreset_rx
.Lrx_exit:
    rjmp .Ltwi_ack_exit

.Lrx_job:
    cpi  r25, 0x30
    breq .Lrx_exit
    cpi  r22, CMD_BEGIN
    brne .Lrx_part
    cpi  r23, 28
    brne .Lrx_abort
    /* Require a nonzero job ID and a 32-bit limit in 0..65500. */
    ldd  r22, Z + WS_RX_B1
    ldd  r23, Z + WS_RX_B2
    or   r22, r23
    breq .Lrx_abort
    ldd  r22, Z + WS_RX_DATA + 2
    ldd  r23, Z + WS_RX_DATA + 3
    or   r22, r23
    brne .Lrx_abort
    ldd  r22, Z + WS_RX_DATA
    ldd  r23, Z + WS_RX_DATA + 1
    cpi  r22, lo8(65501)
    ldi  r25, hi8(65501)
    cpc  r23, r25
    brsh .Lrx_abort
    std  Z + WS_STAGE_LIMIT, r22
    std  Z + WS_STAGE_LIMIT + 1, r23
    ldd  r22, Z + WS_RX_B1
    ldd  r23, Z + WS_RX_B2
    std  Z + WS_STAGE_ID, r22
    std  Z + WS_STAGE_ID + 1, r23
    andi r24, ~(1 << FLG_HAVE_TAIL_BIT)
    std  Z + WS_FLAGS, r24
    clr  r22
    ldi  r25, WS_RX_DATA + 4
    rjmp .Lrx_copy

.Lrx_part:
    cpi  r23, 24
    brne .Lrx_bad_part
    ldd  r23, Z + WS_STAGE_ID
    ldd  r25, Z + WS_STAGE_ID + 1
    or   r23, r25
    breq .Lrx_bad_part
    ldd  r23, Z + WS_RX_B1
    ldd  r25, Z + WS_STAGE_ID
    cp   r23, r25
    ldd  r23, Z + WS_RX_B2
    ldd  r25, Z + WS_STAGE_ID + 1
    cpc  r23, r25
    brne .Lrx_bad_part
    cpi  r22, CMD_TAIL
    brne 1f
    ori  r24, (1 << FLG_HAVE_TAIL_BIT)
    std  Z + WS_FLAGS, r24
    ldi  r22, PART_LEN
    rjmp 2f
1:  cpi  r22, CMD_START
    brne .Lrx_bad_part
    sbrs r24, FLG_HAVE_TAIL_BIT
    rjmp .Lrx_bad_part
    rjmp .Lcommit_upload
2:  ldi  r25, WS_RX_DATA
    rjmp .Lrx_copy
.Lrx_bad_part:
    rjmp .Lrx_abort

/* Copy only validated BEGIN / TAIL data into the upload area. */
.Lrx_copy:
    ldd  r24, Z + WS_T1_OVF24
    std  Z + WS_LOAD_OVF, r24
    push r26
    push r27
    ldi  r26, lo8(.Lpending)
    ldi  r27, hi8(.Lpending)
    add  r26, r22
    adc  r27, r1
    add  r30, r25
    adc  r31, r1
    ldi  r24, PART_LEN
1:  ld   r23, Z+
    st   X+, r23
    dec  r24
    brne 1b
    pop  r27
    pop  r26
    rjmp .Ltwi_ack_exit
/* A validated START is the single commit point. The previous job may
 * have finished between frames. Keep its timestamps for idle accounting.
 * No other code sees the new ID until the ISR has finished both copies. */
.Lcommit_upload:
    push r26
    push r27
    ldi  r26, lo8(.Lready)
    ldi  r27, hi8(.Lready)
    ldi  r30, lo8(.Lpending)
    ldi  r31, hi8(.Lpending)
    ldi  r25, STAGED_LEN
1:  ld   r23, Z+
    st   X+, r23
    dec  r25
    brne 1b
    ldi  r30, lo8(.Lws + WS_RX_DATA)
    ldi  r31, hi8(.Lws + WS_RX_DATA)
    ldi  r25, PART_LEN
2:  ld   r23, Z+
    st   X+, r23
    dec  r25
    brne 2b
    ldi  r30, lo8(.Lws)
    ldi  r31, hi8(.Lws)
    ldd  r25, Z + WS_STAGE_ID
    std  Z + WS_JOB_ID, r25
    ldd  r25, Z + WS_STAGE_ID + 1
    std  Z + WS_JOB_ID + 1, r25
    ldd  r25, Z + WS_STAGE_LIMIT
    std  Z + WS_JOB_LIMIT, r25
    ldd  r25, Z + WS_STAGE_LIMIT + 1
    std  Z + WS_JOB_LIMIT + 1, r25
    /* Do not attach the previous job's answer or timing to the new ID. */
    ldi  r26, lo8(.Lws + WS_ANSWER)
    ldi  r27, hi8(.Lws + WS_ANSWER)
    ldi  r25, WS_PKT_CRC - WS_ANSWER
3:  st   X+, r1
    dec  r25
    brne 3b
    pop  r27
    pop  r26
    rcall .Ldiscard_loading
    andi r24, ~(1 << FLG_DELIVERED_BIT)
    ldi  r25, ST_READY
    rcall .Lset_state
    rjmp .Ltwi_ack_exit
.size HYDRA_TWI_VECTOR, .-HYDRA_TWI_VECTOR

/* Helpers below require Z = .Lws. State and status updates are atomic.
 * r24 carries flags, r25 carries the new state. */
.Lset_state:
    out  _SFR_IO_ADDR(GPIOR0), r25
    std  Z + WS_TX_STATE, r25
    andi r24, ~CRC_FLAGS
    std  Z + WS_FLAGS, r24
    ret

/* Bus faults and malformed frames discard only a partial upload. A ready
 * job, a running job and the last complete result all remain available. */
.Lreset_rx:
    out  _SFR_IO_ADDR(OCR0A), r1
    std  Z + WS_IO_IDX, r1
    std  Z + WS_RX_CMD, r1
    ldd  r24, Z + WS_FLAGS
    andi r24, ~((1 << FLG_INFO_PEND_BIT) | (1 << FLG_TX_INFO_BIT) | (1 << FLG_TWI_PROG_BIT))
    std  Z + WS_FLAGS, r24
.Ldiscard_loading:
    std  Z + WS_STAGE_ID, r1
    std  Z + WS_STAGE_ID + 1, r1
    andi r24, ~(1 << FLG_HAVE_TAIL_BIT)
    std  Z + WS_FLAGS, r24
    ret

.Lenable_twi:
    in   r24, _SFR_IO_ADDR(GPIOR1)
    std  Z + WS_ADDR, r24
    lsl  r24
    sts  _SFR_MEM_ADDR(HYDRA_TWAMR), r1
    sts  _SFR_MEM_ADDR(HYDRA_TWAR), r24
    ldi  r24, TWCR_ACK
    sts  _SFR_MEM_ADDR(HYDRA_TWCR), r24
    ret

/* CRC-8/0x07, init 0. Z addresses flash in bytes. Preserve the caller's
 * workspace pointer and propagate carry across flash page boundaries. */
.Lcrc_byte:
    push r30
    push r31
    eor  r24, r25
    ldi  r30, lo8(.Lcrc_tab)
    ldi  r31, hi8(.Lcrc_tab)
    add  r30, r24
    adc  r31, r1
    lpm  r24, Z
    pop  r31
    pop  r30
    ret

.Lcalc_ws_crc18:
    movw r26, r30
.Lcalc_packet_crc18:
    clr  r24
    ldi  r23, 18
1:  ld   r25, X+
    rcall .Lcrc_byte
    dec  r23
    brne 1b
    ret

/* Do not publish a stale CRC if a new frame changes the status while
 * this interruptible calculation is in progress. */
.Lprecompute_status_crc:
    cli
    ldd  r25, Z + WS_FLAGS
    ori  r25, (1 << FLG_CRC_BUSY_BIT)
    std  Z + WS_FLAGS, r25
    sei
    rcall .Lcalc_ws_crc18
    cli
    ldd  r25, Z + WS_FLAGS
    sbrs r25, FLG_CRC_BUSY_BIT
    rjmp 1f
    std  Z + WS_PKT_CRC, r24
    andi r25, ~(1 << FLG_CRC_BUSY_BIT)
    ori  r25, (1 << FLG_CRC_VALID_BIT)
    std  Z + WS_FLAGS, r25
1:  sei
    ret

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
    sbic _SFR_IO_ADDR(EECR), EEPE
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
    in   r0, _SFR_IO_ADDR(SREG)
    cli
    out  _SFR_IO_ADDR(EEDR), r20
    in   r24, _SFR_IO_ADDR(EECR)
    andi r24, ~((1 << EEPM1) | (1 << EEPM0))
    ori  r24, (1 << EEMPE)
    out  _SFR_IO_ADDR(EECR), r24
    sbi  _SFR_IO_ADDR(EECR), EEPE
    out  _SFR_IO_ADDR(SREG), r0
1:  ret

/* Timer1 at F_CPU/64, extended to 40 bits in r26:r25:r24:r23:r22.
 * Read TCNT1L before TCNT1H. If TOV1 was pending, sample again on the
 * new side of the wrap and account for the ISR that has not run yet.
 * The caller holds interrupts off for this bounded read only. */
.Lread_ticks40_cli:
    lds  r22, _SFR_MEM_ADDR(TCNT1L)
    lds  r23, _SFR_MEM_ADDR(TCNT1H)
    ldd  r24, Z + WS_T1_OVF24
    ldd  r25, Z + WS_T1_OVF24 + 1
    ldd  r26, Z + WS_T1_OVF24 + 2
    sbis _SFR_IO_ADDR(TIFR1), TOV1
    ret
    lds  r22, _SFR_MEM_ADDR(TCNT1L)
    lds  r23, _SFR_MEM_ADDR(TCNT1H)
    subi r24, lo8(-1)
    sbci r25, hi8(-1)
    sbci r26, 0xFF
    ret

/* Return elapsed whole milliseconds in r25..r22. Subtract before dividing.
 * 40 bits cover the entire 32-bit millisecond range at either clock.
 * The long division runs with interrupts enabled. The carry after ROL
 * holds the ninth bit of the remainder for divisors above 128. */
.Lmeasure_idle:
    cli
    rcall .Lread_ticks40_cli
    sei
    ldd  r0, Z + WS_FIN_TICKS
    sub  r22, r0
    ldd  r0, Z + WS_FIN_TICKS + 1
    sbc  r23, r0
    ldd  r0, Z + WS_FIN_TICKS + 2
    sbc  r24, r0
    ldd  r0, Z + WS_FIN_TICKS + 3
    sbc  r25, r0
    ldd  r0, Z + WS_FIN_TICKS + 4
    sbc  r26, r0
    clr  r18
    ldi  r19, 40
1:  lsl  r22
    rol  r23
    rol  r24
    rol  r25
    rol  r26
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
 * Watchdog startup and worker initialization
 * -------------------------------------------------------------------------- */
/* Runs in .init3 after CRT0 initializes r1/SP and before .init4 clears .bss.
 * Clearing WDRF in MCUSR precedes the timed four-cycle WDTCSR write because an
 * active WDRF bit forces WDE on at the shortest (~15 ms) prescaler after reset.
 *   - WDT_EN == 1: enables the four-second system-reset watchdog (WDE | WDP3).
 *   - WDT_EN == 0: keeps WDE and WDIE clear in software while selecting WDP3
 *     (4 s) so a chip with the WDTON hardware fuse programmed still uses a 4 s
 *     window rather than 15 ms.
 * A serial bootloader executes immediately after reset, before .init3. Legacy
 * ATmegaBOOT neither clears WDRF nor disables the watchdog during its UART
 * wait window, so a watchdog reset loops inside the bootloader before reaching
 * this hook; legacy bootloaders require WDT_EN = 0 and WDTON unprogrammed.
 * The exported label lets build checks verify the active policy in the ELF.
 * This section falls through into .init4; do not place RET here. */
.section .init3,"ax",@progbits
#if WDT_EN
.global hydra_wdt_4s
hydra_wdt_4s:
#else
.global hydra_wdt_off
hydra_wdt_off:
#endif
    cli
    wdr
    in   r24, _SFR_IO_ADDR(MCUSR)
    andi r24, ~(1 << WDRF)
    out  _SFR_IO_ADDR(MCUSR), r24
    ldi  r24, (1 << WDCE) | (1 << WDE)
#if WDT_EN
    ldi  r25, (1 << WDE) | (1 << WDP3)
#else
    /* WDE and WDIE clear. If WDTON forces WDE, request 4 s as well. */
    ldi  r25, (1 << WDP3)
#endif
    /* Keep both writes adjacent for the timed configuration window. */
    sts  _SFR_MEM_ADDR(WDTCSR), r24
    sts  _SFR_MEM_ADDR(WDTCSR), r25

.section .text,"ax",@progbits
.global initWorker
.type initWorker,@function
initWorker:
    cli
    /* Keep TWI and timers 0/1 powered. */
    in   r24, _SFR_IO_ADDR(ACSR)
    ori  r24, (1 << ACD)
    out  _SFR_IO_ADDR(ACSR), r24
    ldi  r24, (1 << PRADC) | (1 << PRUSART0) | (1 << HYDRA_PRSPI) | (1 << PRTIM2)
    sts  _SFR_MEM_ADDR(HYDRA_PRR), r24

    ldi  r30, lo8(.Lws)
    ldi  r31, hi8(.Lws)
    ldi  r24, WS_ALLOC_LEN
0:  st   Z+, r1
    dec  r24
    brne 0b

    out  _SFR_IO_ADDR(TCCR0A), r1
    out  _SFR_IO_ADDR(TCCR0B), r1
    sts  _SFR_MEM_ADDR(TIMSK0), r1
    out  _SFR_IO_ADDR(TCNT0), r1
    out  _SFR_IO_ADDR(OCR0A), r1
    out  _SFR_IO_ADDR(OCR0B), r1

    sts  _SFR_MEM_ADDR(TCCR1A), r1
    sts  _SFR_MEM_ADDR(TCNT1H), r1
    sts  _SFR_MEM_ADDR(TCNT1L), r1
    ldi  r24, (1 << CS11) | (1 << CS10)
    sts  _SFR_MEM_ADDR(TCCR1B), r24
    ldi  r24, (1 << TOV1)
    out  _SFR_IO_ADDR(TIFR1), r24
    ldi  r24, (1 << TOIE1)
    sts  _SFR_MEM_ADDR(TIMSK1), r24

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
1:  clr  r22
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

    out  _SFR_IO_ADDR(GPIOR1), r25
    out  _SFR_IO_ADDR(GPIOR0), r1
    out  _SFR_IO_ADDR(GPIOR2), r1

    ldi  r30, lo8(.Lws)
    ldi  r31, hi8(.Lws)
    ldi  r24, 0xD8
    std  Z + WS_MAGIC, r24
    ldi  r24, 1
    std  Z + WS_VER, r24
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

    /* Release SDA (A4) and SCL (A5), even if a bootloader used them.
     * Use external pull-ups and a bidirectional level shifter on a 5 V bus. */
    cbi  _SFR_IO_ADDR(DDRC), TWI_SDA_BIT
    cbi  _SFR_IO_ADDR(DDRC), TWI_SCL_BIT
    cbi  _SFR_IO_ADDR(PORTC), TWI_SDA_BIT
    cbi  _SFR_IO_ADDR(PORTC), TWI_SCL_BIT
    rcall .Lenable_twi
    rcall .Lprecompute_status_crc
    ret
.size initWorker, .-initWorker

/* --------------------------------------------------------------------------
 * void serviceWorker(void)
 * Foreground dispatcher invoked from main() below. Requires r1 == 0 and stopped
 * Timer0. When a job is ready or mining, tail-jumps or calls into the private
 * SHA-1 routines in duco_hash_mega328.S, which clobber AVR-GCC call-saved r2..r17.
 * -------------------------------------------------------------------------- */
.global serviceWorker
.type serviceWorker,@function
serviceWorker:
    /* Also service a fuse-forced watchdog. WDR alone does not enable it. */
    wdr
    ldi  r30, lo8(.Lws)
    ldi  r31, hi8(.Lws)

    cli
    lds  r18, _SFR_MEM_ADDR(TCNT1L)
    lds  r19, _SFR_MEM_ADDR(TCNT1H)
    ldd  r24, Z + WS_FLAGS
    sbis _SFR_IO_ADDR(PINC), TWI_SCL_BIT
    rjmp 1f
    andi r24, ~(1 << FLG_TWI_PROG_BIT)
    std  Z + WS_FLAGS, r24
    std  Z + WS_LAST_CLK8, r19
    rjmp 2f
1:  sbrs r24, FLG_TWI_PROG_BIT
    rjmp 3f
    andi r24, ~(1 << FLG_TWI_PROG_BIT)
    std  Z + WS_FLAGS, r24
    std  Z + WS_LAST_CLK8, r19
    rjmp 2f
3:  ldd  r25, Z + WS_LAST_CLK8
    mov  r22, r19
    sub  r22, r25
    cpi  r22, TICKS_100MS
    brlo 2f
    sts  _SFR_MEM_ADDR(HYDRA_TWCR), r1
    rcall .Lreset_rx
    rcall .Lenable_twi
    std  Z + WS_LAST_CLK8, r19
2:  /* A missing next frame can also leave SCL high indefinitely. Allow
     * at least one second between valid parts and expire only ST_LOADING.
     * Keep any status read already in progress intact. */
    ldd  r25, Z + WS_STAGE_ID
    ldd  r22, Z + WS_STAGE_ID + 1
    or   r25, r22
    breq 4f
    ldd  r22, Z + WS_T1_OVF24
    ldd  r25, Z + WS_LOAD_OVF
    sub  r22, r25
    cpi  r22, UPLOAD_OVF
    brlo 4f
    ldd  r24, Z + WS_FLAGS
    rcall .Ldiscard_loading
4:  sei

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
    in   r25, _SFR_IO_ADDR(GPIOR2)
    tst  r25
    breq .Lsvc_ready
    rcall .Lsave_address
    cli
    out  _SFR_IO_ADDR(GPIOR1), r25
    out  _SFR_IO_ADDR(GPIOR2), r1
    ldd  r24, Z + WS_FLAGS
    andi r24, ~CRC_FLAGS
    std  Z + WS_FLAGS, r24
    rcall .Lenable_twi
    sei
    rcall .Lprecompute_status_crc

.Lsvc_ready:
    in   r24, _SFR_IO_ADDR(GPIOR0)
    cpi  r24, ST_READY
    breq 1f
    rjmp .Lsvc_mine

1:  clr  r22
    clr  r23
    movw r24, r22
    ldd  r18, Z + WS_FLAGS
    sbrc r18, FLG_HAVE_FIN_BIT
    rcall .Lmeasure_idle

    /* Publish all four idle bytes together for the latest ready job. */
    cli
    in   r18, _SFR_IO_ADDR(GPIOR0)
    cpi  r18, ST_READY
    breq 2f
    sei
    ret
2:  std  Z + WS_IDLE_MS, r22
    std  Z + WS_IDLE_MS + 1, r23
    std  Z + WS_IDLE_MS + 2, r24
    std  Z + WS_IDLE_MS + 3, r25
    ldd  r24, Z + WS_FLAGS
    andi r24, ~(1 << FLG_HAVE_FIN_BIT)
    ldi  r25, ST_MINING
    rcall .Lset_state
    sei
    rcall .Lprecompute_status_crc

    /* Keep the same compute-time boundary as the original worker. */
    cli
    rcall .Lread_ticks40_cli
    std  Z + WS_START_TICKS + 0, r22
    std  Z + WS_START_TICKS + 1, r23
    std  Z + WS_START_TICKS + 2, r24
    std  Z + WS_START_TICKS + 3, r25
    sei

    /* A newer START can supersede this copy. Only the foreground
     * enters ST_MINING. Check it again before using the copied job. */
    ldi  r26, lo8(ducoW)
    ldi  r27, hi8(ducoW)
    ldi  r30, lo8(.Lready)
    ldi  r31, hi8(.Lready)
    ldi  r18, READY_LEN
3:  ld   r0, Z+
    st   X+, r0
    dec  r18
    brne 3b
    in   r18, _SFR_IO_ADDR(GPIOR0)
    cpi  r18, ST_MINING
    breq 4f
    ret
4:
    jmp  hydraPrepareJobAsm

.Lsvc_mine:
    cpi  r24, ST_MINING
    breq 8f
    ret
8:  ldd  r24, Z + WS_JOB_LIMIT + 0
    ldd  r25, Z + WS_JOB_LIMIT + 1
    call hydraMineBatchAsm

    in   r18, _SFR_IO_ADDR(GPIOR0)
    cpi  r18, ST_MINING
    breq 9f
    ret
9:  tst  r22
    brne 1f
    ret
1:  movw r20, r24
    clt
    cpi  r22, 1
    brne .Lsvc_done
    set

.Lsvc_done:
    ldi  r30, lo8(.Lws)
    ldi  r31, hi8(.Lws)
    cli
    in   r26, _SFR_IO_ADDR(GPIOR0)
    cpi  r26, ST_MINING
    breq 1f
    sei
    ret
1:  rcall .Lread_ticks40_cli
    std  Z + WS_FIN_TICKS + 0, r22
    std  Z + WS_FIN_TICKS + 1, r23
    std  Z + WS_FIN_TICKS + 2, r24
    std  Z + WS_FIN_TICKS + 3, r25
    std  Z + WS_FIN_TICKS + 4, r26
    sei

    ldd  r0, Z + WS_START_TICKS + 0
    sub  r22, r0
    ldd  r0, Z + WS_START_TICKS + 1
    sbc  r23, r0
    ldd  r0, Z + WS_START_TICKS + 2
    sbc  r24, r0
    ldd  r0, Z + WS_START_TICKS + 3
    sbc  r25, r0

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
    in   r26, _SFR_IO_ADDR(GPIOR0)
    cpi  r26, ST_MINING
    brne 5f
    std  Z + WS_ANSWER + 0, r20
    std  Z + WS_ANSWER + 1, r21
    std  Z + WS_COMPUTE_US + 0, r22
    std  Z + WS_COMPUTE_US + 1, r23
    std  Z + WS_COMPUTE_US + 2, r24
    std  Z + WS_COMPUTE_US + 3, r25
    ldd  r24, Z + WS_FLAGS
    ori  r24, (1 << FLG_HAVE_FIN_BIT)
    ldi  r25, ST_EXHAUSTED
    brtc 6f
    ldi  r25, ST_FOUND
6:  rcall .Lset_state
    sei
    rjmp .Lprecompute_status_crc
5:  sei
    ret
.size serviceWorker, .-serviceWorker

/* Strong entry point overriding the Arduino core main(). Bypasses Arduino init()
 * so Timer0 remains stopped for private TCNT0/OCR0A/OCR0B use, establishes r1 = 0,
 * clears SREG, initializes SP = RAMEND, runs initWorker once and spins in
 * serviceWorker without keeping live state in call-saved registers r2..r17. */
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

/* CRC-8 lookup table in program memory, indexed by previous CRC XOR byte. */
.Lcrc_tab:
    .byte 0x00, 0x07, 0x0E, 0x09, 0x1C, 0x1B, 0x12, 0x15, 0x38, 0x3F, 0x36, 0x31, 0x24, 0x23, 0x2A, 0x2D
    .byte 0x70, 0x77, 0x7E, 0x79, 0x6C, 0x6B, 0x62, 0x65, 0x48, 0x4F, 0x46, 0x41, 0x54, 0x53, 0x5A, 0x5D
    .byte 0xE0, 0xE7, 0xEE, 0xE9, 0xFC, 0xFB, 0xF2, 0xF5, 0xD8, 0xDF, 0xD6, 0xD1, 0xC4, 0xC3, 0xCA, 0xCD
    .byte 0x90, 0x97, 0x9E, 0x99, 0x8C, 0x8B, 0x82, 0x85, 0xA8, 0xAF, 0xA6, 0xA1, 0xB4, 0xB3, 0xBA, 0xBD
    .byte 0xC7, 0xC0, 0xC9, 0xCE, 0xDB, 0xDC, 0xD5, 0xD2, 0xFF, 0xF8, 0xF1, 0xF6, 0xE3, 0xE4, 0xED, 0xEA
    .byte 0xB7, 0xB0, 0xB9, 0xBE, 0xAB, 0xAC, 0xA5, 0xA2, 0x8F, 0x88, 0x81, 0x86, 0x93, 0x94, 0x9D, 0x9A
    .byte 0x27, 0x20, 0x29, 0x2E, 0x3B, 0x3C, 0x35, 0x32, 0x1F, 0x18, 0x11, 0x16, 0x03, 0x04, 0x0D, 0x0A
    .byte 0x57, 0x50, 0x59, 0x5E, 0x4B, 0x4C, 0x45, 0x42, 0x6F, 0x68, 0x61, 0x66, 0x73, 0x74, 0x7D, 0x7A
    .byte 0x89, 0x8E, 0x87, 0x80, 0x95, 0x92, 0x9B, 0x9C, 0xB1, 0xB6, 0xBF, 0xB8, 0xAD, 0xAA, 0xA3, 0xA4
    .byte 0xF9, 0xFE, 0xF7, 0xF0, 0xE5, 0xE2, 0xEB, 0xEC, 0xC1, 0xC6, 0xCF, 0xC8, 0xDD, 0xDA, 0xD3, 0xD4
    .byte 0x69, 0x6E, 0x67, 0x60, 0x75, 0x72, 0x7B, 0x7C, 0x51, 0x56, 0x5F, 0x58, 0x4D, 0x4A, 0x43, 0x44
    .byte 0x19, 0x1E, 0x17, 0x10, 0x05, 0x02, 0x0B, 0x0C, 0x21, 0x26, 0x2F, 0x28, 0x3D, 0x3A, 0x33, 0x34
    .byte 0x4E, 0x49, 0x40, 0x47, 0x52, 0x55, 0x5C, 0x5B, 0x76, 0x71, 0x78, 0x7F, 0x6A, 0x6D, 0x64, 0x63
    .byte 0x3E, 0x39, 0x30, 0x37, 0x22, 0x25, 0x2C, 0x2B, 0x06, 0x01, 0x08, 0x0F, 0x1A, 0x1D, 0x14, 0x13
    .byte 0xAE, 0xA9, 0xA0, 0xA7, 0xB2, 0xB5, 0xBC, 0xBB, 0x96, 0x91, 0x98, 0x9F, 0x8A, 0x8D, 0x84, 0x83
    .byte 0xDE, 0xD9, 0xD0, 0xD7, 0xC2, 0xC5, 0xCC, 0xCB, 0xE6, 0xE1, 0xE8, 0xEF, 0xFA, 0xFD, 0xF4, 0xF3
