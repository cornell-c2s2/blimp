/*
 * UART driver API: uart_putc, uart_puts for debug output, and
 * uart_try_getc for console input.
 */

#pragma once
#include "types.h"

void uart_init(void);
void uart_putc(char c);
void uart_puts(const char *s);

/* The next received character, or -1 if none is waiting. Non-blocking */
int uart_try_getc(void);