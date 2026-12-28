/* Ultra-compact avr25 USI Hydra I2C v1 worker runtime for ATtiny25 / ATtiny45 / ATtiny85.
 * Compiled when USIDR is defined; ATmega328P simavr_check uses TWDR in Worker.cpp.
 *
 * Zero-SRAM hardware register map:
 *   GPIOR0 = Bus::State (Idle=0, Loading=1, Ready=2, Mining=3, Found=4, Exhausted=5)
 *   GPIOR1 = active 7-bit I2C slave address
 *   GPIOR2 = last SCL activity (ATtiny25) or pending address (45/85)
 *   OCR0A  = USI state-machine phase (Timer0 runs in Normal mode WGM0=0, OC0A disconnected)
 *   OCR0B  = USI running CRC-8       (Timer0 runs in Normal mode WGM0=0, OC0B disconnected)
 */
#include <avr/io.h>
#include "Profile.h"

#if defined(USIDR)

#define USI_SDA_BIT 0
#define USI_SCL_BIT 2

#define ST_IDLE      0
#define ST_LOADING   1
#define ST_READY     2
#define ST_MINING    3
#define ST_FOUND     4
#define ST_EXHAUSTED 5

#define CMD_BEGIN    1
#define CMD_TAIL     2
#define CMD_START    3
#define CMD_SETADDR  4
#define CMD_GETINFO  5

#define PH_CHECK_ADDR 0
#define PH_SEND_DATA  1
#define PH_REQ_ACK    2
#define PH_CHECK_ACK  3
#define PH_RECV_DATA  4
#define PH_STORE_BYTE 5

#define FLG_INFO_PEND_BIT  0
#define FLG_HAVE_TAIL_BIT  1
#define FLG_DELIVERED_BIT  2
#define FLG_HAVE_FIN_BIT   4
#define FLG_RX_PEND_BIT    6
#define FLG_TX_INFO_BIT    7

#if F_CPU == 16500000UL
  #define FCPU_HZ     16500000
  #define TICKS_100MS 101
  #define TICKS_125MS 126
#elif F_CPU == 16000000UL
  #define FCPU_HZ     16000000
  #define TICKS_100MS 98
  #define TICKS_125MS 122
#elif F_CPU == 20000000UL
  #define FCPU_HZ     20000000
  #define TICKS_100MS 122
  #define TICKS_125MS 153
#elif F_CPU == 24000000UL
  #define FCPU_HZ     24000000
  #define TICKS_100MS 146
  #define TICKS_125MS 183
#elif F_CPU == 18432000UL
  #define FCPU_HZ     18432000
  #define TICKS_100MS 113
  #define TICKS_125MS 141
#elif F_CPU == 14745600UL
  #define FCPU_HZ     14745600
  #define TICKS_100MS 90
  #define TICKS_125MS 113
#elif F_CPU == 12800000UL
  #define FCPU_HZ     12800000
  #define TICKS_100MS 78
  #define TICKS_125MS 98
#elif F_CPU == 12000000UL
  #define FCPU_HZ     12000000
  #define TICKS_100MS 73
  #define TICKS_125MS 92
#elif F_CPU == 8000000UL
  #define FCPU_HZ     8000000
  #define TICKS_100MS 49
  #define TICKS_125MS 61
#elif F_CPU == 6400000UL
  #define FCPU_HZ     6400000
  #define TICKS_100MS 39
  #define TICKS_125MS 49
#elif F_CPU == 4000000UL
  #define FCPU_HZ     4000000
  #define TICKS_100MS 24
  #define TICKS_125MS 31
#elif F_CPU == 2000000UL
  #define FCPU_HZ     2000000
  #define TICKS_100MS 12
  #define TICKS_125MS 15
#elif F_CPU == 1000000UL
  #define FCPU_HZ     1000000
  #define TICKS_100MS 6
  #define TICKS_125MS 8
#else
  #error "Unsupported F_CPU clock in worker_usi.S; select a standard ATTinyCore clock"
#endif

#if WORKER_SLOT > 32
  #define FIXED_I2C_ADDR (0x10 + WORKER_SLOT)
#elif WORKER_SLOT > 0
  #define FIXED_I2C_ADDR (0x10 + WORKER_SLOT - 1)
#endif

/* Only the ATtiny25 profile needs a compact USI state. Keep the full
 * target, the status frame and the hardware stack independent.
 * Timer1 is stopped in normal mode. Its compare and dead-time
 * registers are reserved here. PCMSK holds a 0..30 byte index with
 * pin-change interrupts disabled. Timer0 and USI remain active. */
#if TINY_PROFILE == 25
#define WS_BYTES      11
#define WS_TX_STATE   0
#define WS_RX_CMD     0
#define WS_JOB_ID     1
#define WS_CANDIDATE  3
#define WS_IDLE_MS16  5
#define WS_OVF0       7
#define WS_OVF1       8
#define WS_OVF2       9
#define WS_FLAGS      10
#define WS_IO_IDX          _SFR_IO_ADDR(PCMSK)
#define WS_STREAM_PTR      _SFR_IO_ADDR(OCR1B)
#define WS_RX_B1           _SFR_IO_ADDR(OCR1B)
#define WS_LED_STEPS       _SFR_IO_ADDR(OCR1A)
#define WS_LED_CHG8        _SFR_IO_ADDR(OCR1C)
#define WS_LAST_CLK8       _SFR_IO_ADDR(GPIOR2)
/* A setup-only request cannot coexist with an assigned job or result. */
#define WS_PENDING_ADDR    _SFR_IO_ADDR(DT1A)
#define WS_JOB_LIMIT_0     _SFR_IO_ADDR(DT1A)
#define WS_JOB_LIMIT_1     _SFR_IO_ADDR(DT1B)
#define WS_FIN_OVF16_0     _SFR_IO_ADDR(DT1A)
#define WS_FIN_OVF16_1     _SFR_IO_ADDR(DT1B)

.macro ws_read reg, field
    in   \reg, \field
.endm
.macro ws_write field, reg
    out  \field, \reg
.endm
#else
#define WS_BYTES       22
#define WS_PENDING_ADDR _SFR_IO_ADDR(GPIOR2)
/* 22-byte `.Lws` layout in .bss:
 *   Bytes 0..4   -> Hydra wire status pkt[3..7]   (state, jobId16, answer16_lo)
 *   Bytes 5..10  -> Hydra wire status pkt[10..15] (timeMetric32, idleMs16)
 *   pkt[0..2] (0xD8, 0x01, GPIOR1), pkt[8..9] (0x0000), and pkt[16..17] (0x0000)
 *   are synthesized on the fly during I2C transmission. */
#define WS_TX_STATE   0   /* latched GPIOR0 on SLA+R (shared with WS_RX_CMD on SLA+W) */
#define WS_RX_CMD     0   /* active command on SLA+W (finalized before any SLA+R) */
#define WS_JOB_ID     1   /* uint16_t (pkt[4..5]) */
#define WS_CANDIDATE  3   /* uint16_t (pkt[6..7]) */
#define WS_TIMEMETRIC 5   /* uint32_t (pkt[10..13]) */
#define WS_IDLE_MS16  9   /* uint16_t (pkt[14..15]) */

#define WS_FLAGS      11  /* uint8_t */
#define WS_IO_IDX     12  /* uint8_t */
#define WS_RX_B1      13  /* uint8_t (idx==1 RX byte; shared with WS_STREAM_PTR at idx>=2) */
#define WS_STREAM_PTR 13  /* uint8_t (0..63 write ptr during ST_LOADING, >=64 disabled) */
#define WS_OVF0       14  /* uint8_t */
#define WS_OVF1       15  /* uint8_t */
#define WS_OVF2       16  /* uint8_t */
#define WS_LED_STEPS  17  /* uint8_t */
#define WS_LED_CHG8   18  /* uint8_t */
#define WS_LAST_CLK8  19  /* uint8_t */
#define WS_JOB_LIMIT  20  /* uint16_t (active during ST_MINING; shared with WS_FIN_OVF16) */
#define WS_FIN_OVF16  20  /* uint16_t (latched when ST_MINING finishes, read at ST_READY) */

#define WS_JOB_LIMIT_0 (WS_JOB_LIMIT + 0)
#define WS_JOB_LIMIT_1 (WS_JOB_LIMIT + 1)
#define WS_FIN_OVF16_0 (WS_FIN_OVF16 + 0)
#define WS_FIN_OVF16_1 (WS_FIN_OVF16 + 1)
.macro ws_read reg, field
    ldd  \reg, Z + \field
.endm
.macro ws_write field, reg
    std  Z + \field, \reg
.endm
#endif

.section .bss.workerUsi,"aw",@nobits
.Lws:
    .skip WS_BYTES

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
 * TIM0_OVF_vect: 24-bit overflow counter
 * -------------------------------------------------------------------------- */
.global TIM0_OVF_vect
.type TIM0_OVF_vect,@function
TIM0_OVF_vect:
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
.size TIM0_OVF_vect, .-TIM0_OVF_vect

/* --------------------------------------------------------------------------
 * USI_START_vect: handles START and Repeated-START
 * -------------------------------------------------------------------------- */
.global USI_START_vect
.type USI_START_vect,@function
USI_START_vect:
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
    ws_write WS_LAST_CLK8, r24

    rcall .Lfinalize_rx
    out  _SFR_IO_ADDR(OCR0A), r1
    cbi  _SFR_IO_ADDR(DDRB), USI_SDA_BIT

1:  sbis _SFR_IO_ADDR(PINB), USI_SCL_BIT
    rjmp 2f
    sbis _SFR_IO_ADDR(PINB), USI_SDA_BIT
    rjmp 1b
2:  ldi  r24, (1 << USISIE) | (1 << USIOIE) | (1 << USIWM1) | (1 << USIWM0) | (1 << USICS1)
    sbic _SFR_IO_ADDR(PINB), USI_SDA_BIT
    ldi  r24, (1 << USISIE) | (1 << USIWM1) | (1 << USICS1)
    out  _SFR_IO_ADDR(USICR), r24

    ldi  r24, (1 << USISIF) | (1 << USIOIF) | (1 << USIPF) | (1 << USIDC)
    rjmp .Lovf_out_sr
.size USI_START_vect, .-USI_START_vect

/* --------------------------------------------------------------------------
 * USI_OVF_vect: zero-buffer RX/TX state machine
 * -------------------------------------------------------------------------- */
.global USI_OVF_vect
.type USI_OVF_vect,@function
USI_OVF_vect:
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
    ws_write WS_LAST_CLK8, r24
    ldd  r24, Z + WS_FLAGS

    in   r22, _SFR_IO_ADDR(OCR0A)
    tst  r22
    brne .Lovf_non_zero

    /* PH_CHECK_ADDR */
    in   r23, _SFR_IO_ADDR(USIDR)
    mov  r25, r23
    lsr  r25
    in   r22, _SFR_IO_ADDR(GPIOR1)
    cp   r25, r22
    brne .Lovf_reset_bus

    ws_write WS_IO_IDX, r1
    out  _SFR_IO_ADDR(OCR0B), r1
    sbrs r23, 0
    rjmp .Lsla_w

    /* SLA+R */
    sbrs r24, FLG_INFO_PEND_BIT
    rjmp 1f
    andi r24, ~(1 << FLG_INFO_PEND_BIT)
    ori  r24, (1 << FLG_TX_INFO_BIT)
    rjmp 2f
1:  andi r24, ~(1 << FLG_TX_INFO_BIT)
    in   r25, _SFR_IO_ADDR(GPIOR0)
    std  Z + WS_TX_STATE, r25
2:  std  Z + WS_FLAGS, r24
    ldi  r22, PH_SEND_DATA
    rjmp .Lset_phase_ack

.Lsla_w:
    andi r24, ~(1 << FLG_INFO_PEND_BIT)
    ori  r24, (1 << FLG_RX_PEND_BIT)
    std  Z + WS_FLAGS, r24
    std  Z + WS_RX_CMD, r1
    ldi  r22, PH_RECV_DATA
    rjmp .Lset_phase_ack

.Lovf_non_zero:
    cpi  r22, PH_REQ_ACK
    breq .Ldo_req_ack
    cpi  r22, PH_RECV_DATA
    breq .Ldo_recv_data
    cpi  r22, PH_SEND_DATA
    breq .Ldo_send_data
    cpi  r22, PH_CHECK_ACK
    breq .Ldo_check_ack
    rjmp .Ldo_store_byte

.Ldo_check_ack:
    sbis _SFR_IO_ADDR(USIDR), 0
    rjmp .Ldo_send_data
    sbrc r24, FLG_TX_INFO_BIT
    rjmp .Lovf_reset_bus
    sbrc r24, FLG_DELIVERED_BIT
    rjmp .Lovf_reset_bus
    ws_read r25, WS_IO_IDX
    cpi  r25, 19
    brne .Lovf_reset_bus
    ldd  r25, Z + WS_TX_STATE
    cpi  r25, ST_FOUND
    brne .Lovf_reset_bus
    ori  r24, (1 << FLG_DELIVERED_BIT)
    std  Z + WS_FLAGS, r24
    ws_read r25, WS_LED_STEPS
    cpi  r25, 60
    brsh .Lovf_reset_bus
    subi r25, lo8(-2)
    ws_write WS_LED_STEPS, r25
.Lovf_reset_bus:
    rcall .Lusi_start_mode
    rjmp .Lusr_exit_short

.Ldo_req_ack:
    ldi  r22, PH_CHECK_ACK
    out  _SFR_IO_ADDR(OCR0A), r22
    cbi  _SFR_IO_ADDR(DDRB), USI_SDA_BIT
    out  _SFR_IO_ADDR(USIDR), r1
    ldi  r24, (1 << USIOIF) | (1 << USIPF) | (1 << USIDC) | (0x0E << USICNT0)
    rjmp .Lovf_out_sr

.Ldo_recv_data:
    ldi  r22, PH_STORE_BYTE
    out  _SFR_IO_ADDR(OCR0A), r22
    cbi  _SFR_IO_ADDR(DDRB), USI_SDA_BIT
    rjmp .Lovf_clr_cnt

.Ldo_send_data:
    ldi  r23, 18
    sbrc r24, FLG_TX_INFO_BIT
    ldi  r23, 12
    ws_read r25, WS_IO_IDX
    cp   r23, r25
    brlo .Ltx_ff
    mov  r22, r25
    inc  r22
    ws_write WS_IO_IDX, r22
    cp   r25, r23
    in   r22, _SFR_IO_ADDR(OCR0B)
    breq .Ltx_put

    sbrc r24, FLG_TX_INFO_BIT
    rjmp .Ltx_info_byte

    clr  r23
    cpi  r25, 16
    brsh .Ltx_crc_go
    subi r25, 3
    brcs .Ltx_hdr012
    cpi  r25, 5
    brlo .Ltx_ld_ws
    cpi  r25, 7
    brlo .Ltx_crc_go
#if TINY_PROFILE == 25
    /* After subtracting 3, offsets 7..10 select the elapsed time.
     * Expose the saved bytes only for a latched terminal state. */
    cpi  r25, 11
    brlo .Ltx_time25
    subi r25, 6
    rjmp .Ltx_ld_ws
.Ltx_time25:
    ldd  r23, Z + WS_TX_STATE
    cpi  r23, ST_FOUND
    ldi  r23, 0
    brlo .Ltx_crc_go
    ldi  r30, lo8(ducoW - 7)
    ldi  r31, hi8(ducoW - 7)
#else
    subi r25, 2
#endif
.Ltx_ld_ws:
    add  r30, r25
    adc  r31, r1
    ld   r23, Z
    rjmp .Ltx_restore_z

.Ltx_hdr012:
    ldi  r23, 0xD8
    cpi  r25, lo8(-3)
    breq .Ltx_crc_go
    ldi  r23, 0x01
    cpi  r25, lo8(-2)
    breq .Ltx_crc_go
    in   r23, _SFR_IO_ADDR(GPIOR1)
    rjmp .Ltx_crc_go

.Ltx_info_byte:
    ldi  r30, lo8(.Ldevice_info)
    ldi  r31, hi8(.Ldevice_info)
    add  r30, r25
    adc  r31, r1
    lpm  r23, Z
.Ltx_restore_z:
    ldi  r30, lo8(.Lws)
    ldi  r31, hi8(.Lws)
.Ltx_crc_go:
    mov  r24, r22
    mov  r25, r23
    rcall .Lcrc_byte
    out  _SFR_IO_ADDR(OCR0B), r24
    mov  r22, r23
    rjmp .Ltx_put

.Ltx_ff:
    subi r23, lo8(-2)
    ws_write WS_IO_IDX, r23
    ldi  r22, 0xFF
.Ltx_put:
    out  _SFR_IO_ADDR(USIDR), r22
    ldi  r22, PH_REQ_ACK
    out  _SFR_IO_ADDR(OCR0A), r22
    sbi  _SFR_IO_ADDR(DDRB), USI_SDA_BIT
.Lovf_clr_cnt:
    ldi  r24, (1 << USIOIF) | (1 << USIPF) | (1 << USIDC)
    rjmp .Lovf_out_sr

.Ldo_store_byte:
    in   r25, _SFR_IO_ADDR(USIDR)
    mov  r23, r25
    in   r24, _SFR_IO_ADDR(OCR0B)
    rcall .Lcrc_byte
    out  _SFR_IO_ADDR(OCR0B), r24

    ws_read r22, WS_IO_IDX
    cpi  r22, 30
    brsh 1f
    mov  r24, r22
    inc  r24
    ws_write WS_IO_IDX, r24
1:  tst  r22
    brne 2f
    std  Z + WS_RX_CMD, r23
    rjmp .Lrx_ack
2:  cpi  r22, 1
    brne .Lrx_idx_ge2
    ws_write WS_RX_B1, r23
    rjmp .Lrx_ack

.Lrx_idx_ge2:
    cpi  r22, 2
    brne .Lrx_stream_data

    ldi  r22, 0x80
    ldd  r24, Z + WS_RX_CMD
    cpi  r24, CMD_SETADDR
    breq .Lrx_ack
    in   r25, _SFR_IO_ADDR(GPIOR1)
    cpi  r25, 0x30
    breq .Lrx_set_ptr
    ws_read r25, WS_RX_B1
    cpi  r24, CMD_BEGIN
    brne .Lrx_verify_id
    std  Z + WS_JOB_ID + 0, r25
    std  Z + WS_JOB_ID + 1, r23
    or   r25, r23
    breq .Lrx_set_ptr
    ldi  r25, ST_LOADING
    out  _SFR_IO_ADDR(GPIOR0), r25
    clr  r22
    rjmp .Lrx_set_ptr

.Lrx_verify_id:
    in   r24, _SFR_IO_ADDR(GPIOR0)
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
    ws_write WS_STREAM_PTR, r22
    rjmp .Lrx_ack

.Lrx_stream_data:
    in   r24, _SFR_IO_ADDR(GPIOR0)
    cpi  r24, ST_LOADING
    brne .Lrx_ack
    ws_read r22, WS_STREAM_PTR
    cpi  r22, 64
    brsh .Lrx_ack
    mov  r24, r22
    inc  r24
    ws_write WS_STREAM_PTR, r24
    ldi  r30, lo8(ducoW)
    ldi  r31, hi8(ducoW)
    add  r30, r22
    adc  r31, r1
    st   Z, r23
    ldi  r30, lo8(.Lws)
    ldi  r31, hi8(.Lws)

.Lrx_ack:
    ldi  r22, PH_RECV_DATA
.Lset_phase_ack:
    out  _SFR_IO_ADDR(OCR0A), r22
    out  _SFR_IO_ADDR(USIDR), r1
    sbi  _SFR_IO_ADDR(DDRB), USI_SDA_BIT
    ldi  r24, (1 << USIOIF) | (1 << USIPF) | (1 << USIDC) | (0x0E << USICNT0)
.Lovf_out_sr:
    out  _SFR_IO_ADDR(USISR), r24

.Lusr_exit_short:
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
.size USI_OVF_vect, .-USI_OVF_vect

/* --------------------------------------------------------------------------
 * Protocol & Hardware Helpers
 * -------------------------------------------------------------------------- */
.Lusi_start_mode:
    cbi  _SFR_IO_ADDR(DDRB), USI_SDA_BIT
    ldi  r24, (1 << USISIE) | (1 << USIWM1) | (1 << USICS1)
    out  _SFR_IO_ADDR(USICR), r24
    ldi  r24, (1 << USIOIF) | (1 << USIPF) | (1 << USIDC)
    out  _SFR_IO_ADDR(USISR), r24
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

.Lfinalize_rx:
    ldd  r24, Z + WS_FLAGS
    sbrs r24, FLG_RX_PEND_BIT
    ret
    andi r24, ~(1 << FLG_RX_PEND_BIT)
    std  Z + WS_FLAGS, r24

    ldd  r22, Z + WS_RX_CMD
    subi r22, 1
    cpi  r22, 5
    brsh .Lfin_chk_abort
    in   r23, _SFR_IO_ADDR(OCR0B)
    tst  r23
    brne .Lfin_chk_abort

    ldi  r30, lo8(.Lcmd_len)
    ldi  r31, hi8(.Lcmd_len)
    add  r30, r22
    adc  r31, r1
    lpm  r25, Z
    ldi  r30, lo8(.Lws)
    ldi  r31, hi8(.Lws)
    ws_read r23, WS_IO_IDX
    cp   r23, r25
    brne .Lfin_chk_abort

    cpi  r22, CMD_GETINFO - 1
    brne 1f
    ori  r24, (1 << FLG_INFO_PEND_BIT)
    std  Z + WS_FLAGS, r24
    ret

1:  cpi  r22, CMD_SETADDR - 1
    brne 2f
    in   r25, _SFR_IO_ADDR(GPIOR1)
    cpi  r25, 0x30
    brne .Lfin_done
    ws_read r25, WS_RX_B1
    rcall .Lis_assigned_addr
    brcc .Lfin_done
    out  WS_PENDING_ADDR, r25
    ret

2:  in   r25, _SFR_IO_ADDR(GPIOR0)
    cpi  r25, ST_LOADING
    brne .Lfin_done
    tst  r22
    brne 3f
    lds  r22, ducoW + 2
    lds  r23, ducoW + 3
    or   r22, r23
    brne .Lfin_abort
    lds  r22, ducoW + 0
    lds  r23, ducoW + 1
    subi r22, lo8(65501)
    sbci r23, hi8(65501)
    brsh .Lfin_abort
    andi r24, ~((1 << FLG_HAVE_TAIL_BIT) | (1 << FLG_DELIVERED_BIT))
    std  Z + WS_FLAGS, r24
    ret

3:  cpi  r22, CMD_TAIL - 1
    brne 4f
    ori  r24, (1 << FLG_HAVE_TAIL_BIT)
    std  Z + WS_FLAGS, r24
    ret

4:  sbrs r24, FLG_HAVE_TAIL_BIT
    ret
    ldi  r25, ST_READY
    out  _SFR_IO_ADDR(GPIOR0), r25
    ret

.Lfin_chk_abort:
    in   r25, _SFR_IO_ADDR(GPIOR0)
    cpi  r25, ST_LOADING
    brne .Lfin_done
.Lfin_abort:
    out  _SFR_IO_ADDR(GPIOR0), r1
    std  Z + WS_JOB_ID + 0, r1
    std  Z + WS_JOB_ID + 1, r1
.Lfin_done:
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
    sbic _SFR_IO_ADDR(EECR), EEPE
    rjmp .Lee_read
#if E2END > 0xFF
    out  _SFR_IO_ADDR(EEARH), r23
#elif defined(EEARH)
    out  _SFR_IO_ADDR(EEARH), r1
#endif
    out  _SFR_IO_ADDR(EEARL), r22
    sbi  _SFR_IO_ADDR(EECR), EERE
    in   r24, _SFR_IO_ADDR(EEDR)
    ret

.Lsave_address:
    ldi  r22, lo8(E2END - 1)
#if E2END > 0xFF
    ldi  r23, hi8(E2END - 1)
#endif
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
    in   r24, _SFR_IO_ADDR(EECR)
    andi r24, ~((1 << EEPM1) | (1 << EEPM0))
    ori  r24, (1 << EEMPE)
    out  _SFR_IO_ADDR(EECR), r24
    sbi  _SFR_IO_ADDR(EECR), EEPE
    sei
1:  ret

.Lread_ticks32:
    cli
    in   r22, _SFR_IO_ADDR(TCNT0)
    ldd  r23, Z + WS_OVF0
    ldd  r24, Z + WS_OVF1
    ldd  r25, Z + WS_OVF2
    sei
    ret

/* --------------------------------------------------------------------------
 * void initWorker(void)
 * -------------------------------------------------------------------------- */
.global initWorker
.type initWorker,@function
initWorker:
    cli
#ifdef CLKPR
    ldi  r24, (1 << CLKPCE)
    out  _SFR_IO_ADDR(CLKPR), r24
    out  _SFR_IO_ADDR(CLKPR), r1
#endif
#if WDT_EN
    out  _SFR_IO_ADDR(MCUSR), r1
    in   r24, _SFR_IO_ADDR(WDTCR)
    ori  r24, (1 << WDCE) | (1 << WDE)
    ldi  r25, (1 << WDE) | (1 << WDP3)
    out  _SFR_IO_ADDR(WDTCR), r24
    out  _SFR_IO_ADDR(WDTCR), r25
#endif

#if TINY_PROFILE == 25
    out  _SFR_IO_ADDR(TCCR1), r1
    out  _SFR_IO_ADDR(GTCCR), r1
    out  _SFR_IO_ADDR(GIMSK), r1
    ws_write WS_IO_IDX, r1
    ws_write WS_LAST_CLK8, r1
    /* Assembly-only builds may omit the CRT .bss clearing routine.
     * Do this before any EEPROM path can enable interrupts. */
    ldi  r30, lo8(.Lws)
    ldi  r31, hi8(.Lws)
    ldi  r24, WS_BYTES
.Lclear_state25:
    st   Z+, r1
    dec  r24
    brne .Lclear_state25
#endif
    out  _SFR_IO_ADDR(TCCR0A), r1
    ldi  r24, (1 << CS01) | (1 << CS00)
    out  _SFR_IO_ADDR(TCCR0B), r24
    out  _SFR_IO_ADDR(TCNT0), r1
    out  _SFR_IO_ADDR(OCR0A), r1
    out  _SFR_IO_ADDR(OCR0B), r1
    ldi  r24, (1 << TOV0)
    out  _SFR_IO_ADDR(TIFR), r24
    ldi  r24, (1 << TOIE0)
    out  _SFR_IO_ADDR(TIMSK), r24

#if WORKER_SLOT > 0
    ldi  r25, FIXED_I2C_ADDR
    rcall .Lsave_address
#else
    ldi  r22, lo8(E2END - 1)
#if E2END > 0xFF
    ldi  r23, hi8(E2END - 1)
#endif
    rcall .Lee_read
    mov  r25, r24
    rcall .Lis_assigned_addr
    brcc 2f
    inc  r22
    rcall .Lee_read
    com  r24
    cp   r24, r25
    breq 3f
2:  ldi  r25, 0x30
3:
#endif
    out  _SFR_IO_ADDR(GPIOR1), r25
    out  _SFR_IO_ADDR(GPIOR0), r1
    out  WS_PENDING_ADDR, r1

#if LED_ACTIVE_LOW
    sbi  _SFR_IO_ADDR(PORTB), LED_PIN
#else
    cbi  _SFR_IO_ADDR(PORTB), LED_PIN
#endif
    sbi  _SFR_IO_ADDR(DDRB), LED_PIN

    ldi  r30, lo8(.Lws)
    ldi  r31, hi8(.Lws)
    ldi  r24, 4
    ws_write WS_LED_STEPS, r24
    ldi  r24, lo8(-TICKS_125MS)
    ws_write WS_LED_CHG8, r24

    sbi  _SFR_IO_ADDR(PORTB), USI_SCL_BIT
    sbi  _SFR_IO_ADDR(PORTB), USI_SDA_BIT
    sbi  _SFR_IO_ADDR(DDRB), USI_SCL_BIT
    rcall .Lusi_start_mode
    ldi  r24, (1 << USISIF) | (1 << USIOIF) | (1 << USIPF) | (1 << USIDC)
    out  _SFR_IO_ADDR(USISR), r24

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

    /* 1. USI STOP check */
    sbis _SFR_IO_ADDR(USISR), USIPF
    rjmp 1f
    cli
    in   r24, _SFR_IO_ADDR(USISR)
    andi r24, 0x0F
    ori  r24, (1 << USIPF)
    out  _SFR_IO_ADDR(USISR), r24
    rcall .Lfinalize_rx
    sei

    /* 2. Atomic Stuck-SCL (>100 ms low with no USI ISR activity) recovery */
1:  cli
    ldd  r19, Z + WS_OVF0
    sbis _SFR_IO_ADDR(PINB), USI_SCL_BIT
    rjmp 2f
    ws_write WS_LAST_CLK8, r19
    rjmp 3f
2:  ws_read r24, WS_LAST_CLK8
    mov  r25, r19
    sub  r25, r24
    cpi  r25, TICKS_100MS
    brlo 3f
    ldd  r24, Z + WS_FLAGS
    andi r24, ~((1 << FLG_INFO_PEND_BIT) | (1 << FLG_RX_PEND_BIT))
    std  Z + WS_FLAGS, r24
    rcall .Lusi_start_mode
    ws_write WS_LAST_CLK8, r19
3:  sei

    /* 3. Symmetric non-blocking LED blink (125 ms ON / 125 ms OFF) */
    ws_read r22, WS_LED_STEPS
    tst  r22
    breq .Lsvc_addr
    ws_read r24, WS_LED_CHG8
    mov  r25, r19
    sub  r25, r24
    cpi  r25, TICKS_125MS
    brlo .Lsvc_addr
    cli
    ws_read r22, WS_LED_STEPS
    dec  r22
    ws_write WS_LED_STEPS, r22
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
    ws_write WS_LED_CHG8, r19

.Lsvc_addr:
#if TINY_PROFILE == 25
    in   r25, _SFR_IO_ADDR(GPIOR1)
    cpi  r25, 0x30
    brne .Lsvc_ready
#endif
    in   r25, WS_PENDING_ADDR
    tst  r25
    breq .Lsvc_ready
    rcall .Lsave_address
    cli
    out  _SFR_IO_ADDR(GPIOR1), r25
    out  WS_PENDING_ADDR, r1
    sei

.Lsvc_ready:
    in   r24, _SFR_IO_ADDR(GPIOR0)
    cpi  r24, ST_READY
    brne .Lsvc_mine
    cli
    in   r24, _SFR_IO_ADDR(GPIOR0)
    cpi  r24, ST_READY
    breq 5f
    sei
    ret
5:  clr  r22
    clr  r23
    ldd  r24, Z + WS_FLAGS
    sbrs r24, FLG_HAVE_FIN_BIT
    rjmp 6f
    andi r24, ~(1 << FLG_HAVE_FIN_BIT)
    std  Z + WS_FLAGS, r24
    ldd  r22, Z + WS_OVF0
    ldd  r23, Z + WS_OVF1
    ws_read r18, WS_FIN_OVF16_0
    ws_read r19, WS_FIN_OVF16_1
    sub  r22, r18
    sbc  r23, r19
#if F_CPU == 8000000UL
    lsl  r22
    rol  r23
#endif
6:  std  Z + WS_IDLE_MS16 + 0, r22
    std  Z + WS_IDLE_MS16 + 1, r23
    ldi  r26, lo8(ducoW)
    ldi  r27, hi8(ducoW)
    ld   r22, X+
    ld   r23, X+
    sbiw r26, 2
    ws_write WS_JOB_LIMIT_0, r22
    ws_write WS_JOB_LIMIT_1, r23
    std  Z + WS_CANDIDATE + 0, r1
    std  Z + WS_CANDIDATE + 1, r1
    ldi  r24, ST_MINING
    out  _SFR_IO_ADDR(GPIOR0), r24
#if TINY_PROFILE == 25
    /* Rebase Timer0 at job start instead of keeping a 4-byte start
     * timestamp. Carry LED and SCL ages into the new epoch. */
    ldd  r18, Z + WS_OVF0
    ws_read r19, WS_LED_CHG8
    sub  r19, r18
    ws_write WS_LED_CHG8, r19
    ws_read r19, WS_LAST_CLK8
    sub  r19, r18
    ws_write WS_LAST_CLK8, r19
    std  Z + WS_OVF0, r1
    std  Z + WS_OVF1, r1
    std  Z + WS_OVF2, r1
    out  _SFR_IO_ADDR(TCNT0), r1
    ldi  r24, (1 << TOV0)
    out  _SFR_IO_ADDR(TIFR), r24
    sei
#else
    sei

    rcall .Lread_ticks32
    std  Z + WS_TIMEMETRIC + 0, r22
    std  Z + WS_TIMEMETRIC + 1, r23
    std  Z + WS_TIMEMETRIC + 2, r24
    std  Z + WS_TIMEMETRIC + 3, r25
#endif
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

    sbis _SFR_IO_ADDR(GPIOR0), 1
    ret

    ldi  r30, lo8(.Lws)
    ldi  r31, hi8(.Lws)
    clt
    tst  r24
    breq 1f
    set
    rjmp .Lsvc_done
1:  ldd  r24, Z + WS_CANDIDATE + 0
    ldd  r25, Z + WS_CANDIDATE + 1
    ws_read r18, WS_JOB_LIMIT_0
    ws_read r19, WS_JOB_LIMIT_1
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
#if TINY_PROFILE != 25
    ldd  r0, Z + WS_TIMEMETRIC + 0
    sub  r22, r0
    ldd  r0, Z + WS_TIMEMETRIC + 1
    sbc  r23, r0
    ldd  r0, Z + WS_TIMEMETRIC + 2
    sbc  r24, r0
    ldd  r0, Z + WS_TIMEMETRIC + 3
    sbc  r25, r0
#endif

#if F_CPU == 16500000UL && TINY_PROFILE != 25
    movw r18, r22
    movw r20, r24
    ldi  r26, 5
2:  lsr  r21
    ror  r20
    ror  r19
    ror  r18
    dec  r26
    brne 2b
    sub  r22, r18
    sbc  r23, r19
    sbc  r24, r20
    sbc  r25, r21
    ldi  r26, 2
#elif F_CPU == 8000000UL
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
    in   r18, _SFR_IO_ADDR(GPIOR0)
    cpi  r18, ST_MINING
    brne 5f
#if TINY_PROFILE == 25
    /* The workspace is free after completion. Interrupts are off
     * until the time and the matching terminal state are published. */
    ldi  r26, lo8(ducoW)
    ldi  r27, hi8(ducoW)
    st   X+, r22
    st   X+, r23
    st   X+, r24
    st   X, r25
#else
    std  Z + WS_TIMEMETRIC + 0, r22
    std  Z + WS_TIMEMETRIC + 1, r23
    std  Z + WS_TIMEMETRIC + 2, r24
    std  Z + WS_TIMEMETRIC + 3, r25
#endif
    ldd  r18, Z + WS_OVF0
    ldd  r19, Z + WS_OVF1
    ws_write WS_FIN_OVF16_0, r18
    ws_write WS_FIN_OVF16_1, r19
    ldd  r18, Z + WS_FLAGS
    ori  r18, (1 << FLG_HAVE_FIN_BIT)
    std  Z + WS_FLAGS, r18
    ldi  r18, ST_EXHAUSTED
    brtc 6f
    ldi  r18, ST_FOUND
6:  out  _SFR_IO_ADDR(GPIOR0), r18
5:  sei
    ret
.size serviceWorker, .-serviceWorker

.global main
.type main,@function
main:
    /* Reclaim the 2-byte return address pushed by CRT `.init9` since main never returns */
    ldi  r24, lo8(RAMEND)
    out  _SFR_IO_ADDR(SPL), r24
#ifdef SPH
    ldi  r24, hi8(RAMEND)
    out  _SFR_IO_ADDR(SPH), r24
#endif
    rcall initWorker
1:  rcall serviceWorker
    rjmp 1b
.size main, .-main

#endif /* defined(USIDR) */
