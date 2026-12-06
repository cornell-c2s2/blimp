/* src/drivers/uart.c */
#include "uart.h"
#include "arch/platform.h"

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

#elif defined(KOS_PLATFORM_BLIMP)

/* BLIMP simulator terminal: word stores only, and always ready */
void uart_init(void) {}

void uart_putc(char c) {
    *(volatile uint32_t *)UART0_BASE = (uint8_t)c;
}

#else

/* ── QEMU 16550 UART ─────────────────────────────────────────────────────── */
#define UART_THR  (*(volatile uint8_t *)(UART0_BASE + 0x00))
#define UART_LSR  (*(volatile uint8_t *)(UART0_BASE + 0x05))
#define UART_LSR_THRE (1u << 5)                            /* TX hold empty */

void uart_init(void) {
    /* QEMU 16550 is pre-initialized by the emulator */
}

void uart_putc(char c) {
    while ((UART_LSR & UART_LSR_THRE) == 0);
    UART_THR = (uint8_t)c;
}

#endif

void uart_puts(const char *s) {
    while (*s) uart_putc(*s++);
}
