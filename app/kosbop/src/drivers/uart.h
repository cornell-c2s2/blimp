/*
 * UART driver API: uart_putc, uart_puts for debug output.
 */

#pragma once
#include "types.h"

void uart_init(void);
void uart_putc(char c);
void uart_puts(const char *s);