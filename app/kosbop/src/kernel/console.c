/*
 * Console input: a ring buffer filled from the console driver by the timer
 * interrupt, and read a line at a time by tasks.
 */
#include "console.h"
#include "arch/csr.h"
#include "drivers/uart.h"
#include "scheduler.h"

#define CONSOLE_BUF_SIZE 64u /* power of two */
#define CONSOLE_BUF_MASK (CONSOLE_BUF_SIZE - 1u)

static char     buf[CONSOLE_BUF_SIZE];
static uint32_t head; /* next character to read */
static uint32_t tail; /* next free slot; tail - head characters are buffered */
static int      last_was_cr;

/*
 * Takes at most one character: see uart_try_getc. A carriage return ends a
 * line, and a newline right after one is ignored, so "\r", "\n" and "\r\n"
 * each end one line. While the buffer is full, characters are left with
 * the driver until a task makes room.
 */
void console_poll(void) {
    if (tail - head == CONSOLE_BUF_SIZE)
        return;

    int c = uart_try_getc();
    if (c < 0)
        return;

    if (c == '\n' && last_was_cr) {
        last_was_cr = 0;
        return;
    }
    last_was_cr = (c == '\r');
    if (c == '\r')
        c = '\n';

    buf[tail++ & CONSOLE_BUF_MASK] = (char)c;
}

/*
 * Remove up to n - 1 characters of the first line from the buffer, if a
 * whole line is buffered or the buffer is full. Like fgets, a line longer
 * than that is returned over several calls, so nothing is lost and a full
 * buffer cannot get stuck.
 */
static int take_line(char *line, size_t n, size_t *len) {
    uint32_t end = head;
    while (end != tail && buf[end & CONSOLE_BUF_MASK] != '\n')
        end++;

    int has_newline = (end != tail);
    if (!has_newline && tail - head < CONSOLE_BUF_SIZE)
        return 0;

    size_t copied = 0;
    while (head != end && copied + 1 < n)
        line[copied++] = buf[head++ & CONSOLE_BUF_MASK];
    line[copied] = '\0';

    if (head == end && has_newline)
        head++; /* the line ending */
    *len = copied;
    return 1;
}

size_t console_getline(char *line, size_t n) {
    for (;;) {
        /* console_poll runs in the timer interrupt */
        uint32_t interrupts = save_and_disable_machine_interrupts();
        size_t len;
        int    found = take_line(line, n, &len);
        restore_machine_interrupts(interrupts);

        if (found)
            return len;
        task_sleep(1);
    }
}
