/*
 * Console input: characters from the console driver (uart_try_getc) are
 * buffered by the kernel, and tasks read them a line at a time.
 */

#pragma once
#include "types.h"

/* Move a received character, if any, from the console driver into the
 * buffer. Called from the timer interrupt, so at most once per tick. */
void console_poll(void);

/* Wait for a line of input and copy it into line, without the line ending
 * and NUL-terminated. Sleeps until a line arrives, so other tasks run
 * meanwhile. As with fgets, a line longer than n - 1 characters is
 * returned over several calls. n must be at least 2. Returns the length
 * copied. */
size_t console_getline(char *line, size_t n);
