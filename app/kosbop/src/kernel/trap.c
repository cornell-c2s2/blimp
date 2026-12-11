/* src/kernel/trap.c */
#include "trap.h"
#include "arch/platform.h"
#include "drivers/uart.h"
#include "arch/csr.h"
#include "arch/timer.h"
#include "scheduler.h"
#include "console.h"

#define MCAUSE_INTERRUPT_BIT (1u << 31)

void trap_handler(void) {
    uint32_t cause = read_mcause();

    if (cause & MCAUSE_INTERRUPT_BIT) {
        uint32_t code = cause & ~MCAUSE_INTERRUPT_BIT;
        if (code == TIMER_MCAUSE) {
            timer_ack();
            console_poll();
            tick_handler();
        }
    } else {
        uart_puts("EXCEPTION: halting, mcause=");
        /* print mcause as hex */
        for (int i = 7; i >= 0; i--) {
            uint8_t nibble = (cause >> (i * 4)) & 0xF;
            uart_putc(nibble < 10 ? '0' + nibble : 'a' + nibble - 10);
        }
        uart_puts("\r\n");
        for (;;);
    }
}
