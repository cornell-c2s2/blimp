/* src/drivers/uart.c */
#include "uart.h"
#include "arch/platform.h"
#include "arch/csr.h"

#if defined(KOS_PLATFORM_ESP32C3)

/*
 * ESP32-C3 UART0 (TRM §26).
 * The ROM bootloader leaves UART0 at 115200 8N1 on GPIO20/21, so we only
 * need to wait for the TX FIFO to have room before writing.
 *
 * UART_FIFO_REG    (+0x000): write a byte here to transmit
 * UART_STATUS_REG  (+0x01C): bits [19:16] = txfifo_cnt (0–128)
 */
#define UART_FIFO_REG   (*(volatile uint32_t *)(UART0_BASE + 0x000u))
#define UART_STATUS_REG (*(volatile uint32_t *)(UART0_BASE + 0x01Cu))
#define UART_TXFIFO_CNT_MASK  (0xFFu << 16)
#define UART_TXFIFO_FULL      (128u << 16)

void uart_init(void) {
    /* ROM bootloader configures UART0; nothing extra needed for bare TX */
}

void uart_putc(char c) {
    /* spin until there is room in the 128-byte TX FIFO */
    while ((UART_STATUS_REG & UART_TXFIFO_CNT_MASK) >= UART_TXFIFO_FULL);
    UART_FIFO_REG = (uint32_t)(uint8_t)c;
}

int uart_try_getc(void) {
    return -1; /* Input is not supported yet */
}

#elif defined(KOS_PLATFORM_BLIMP)

/*
 * The BLIMP simulator terminal. Word accesses only, and always ready.
 * Reading TERM_RX_PEEK looks at the oldest typed character without
 * removing it or waiting; writing TERM_RX_POP removes it.
 */
#define TERM_RX_PEEK_REG    (*(volatile uint32_t *)TERM_RX_PEEK)
#define TERM_RX_POP_REG     (*(volatile uint32_t *)TERM_RX_POP)
#define TERM_RX_PEEK_VALID  (1u << 31)

void uart_init(void) {}

void uart_putc(char c) {
    *(volatile uint32_t *)UART0_BASE = (uint8_t)c;
}

/*
 * BLIMP sends a store to a device only after it commits, through a store
 * buffer, so the store that removes a character can reach the terminal
 * some cycles later. Until it does, TERM_RX_PEEK still shows that
 * character. Callers must leave time between calls (console_poll runs
 * once per tick).
 */
int uart_try_getc(void) {
    uint32_t peek = TERM_RX_PEEK_REG;
    if ((peek & TERM_RX_PEEK_VALID) == 0)
        return -1;
    TERM_RX_POP_REG = 0; /* remove the character */
    return (int)(peek & 0xFFu);
}

#else

/* ── QEMU 16550 UART ─────────────────────────────────────────────────────── */
#define UART_THR  (*(volatile uint8_t *)(UART0_BASE + 0x00))
#define UART_LSR  (*(volatile uint8_t *)(UART0_BASE + 0x05))
#define UART_RBR  (*(volatile uint8_t *)(UART0_BASE + 0x00))
#define UART_LSR_THRE (1u << 5)                            /* TX hold empty */
#define UART_LSR_DR   (1u << 0)                            /* RX data ready */

void uart_init(void) {
    /* QEMU 16550 is pre-initialized by the emulator */
}

void uart_putc(char c) {
    while ((UART_LSR & UART_LSR_THRE) == 0);
    UART_THR = (uint8_t)c;
}

int uart_try_getc(void) {
    if ((UART_LSR & UART_LSR_DR) == 0)
        return -1;
    return UART_RBR;
}

#endif

/* Interrupts are off while printing, so a task switch cannot split one
 * message with another task's output */
void uart_puts(const char *s) {
    uint32_t interrupts = save_and_disable_machine_interrupts();
    while (*s) uart_putc(*s++);
    restore_machine_interrupts(interrupts);
}
