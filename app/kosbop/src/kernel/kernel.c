/*
 * Kernel entry: init subsystems, create tasks, start scheduler.
 */

#include "types.h"
#include "arch/platform.h"
#include "drivers/uart.h"
#include "arch/csr.h"
#include "arch/timer.h"
#include "task.h"
#include "scheduler.h"
#include "heap.h"
#include "console.h"

extern void trap_entry(void);
extern void trap_vector_table(void);

#if !defined(ESP_PLATFORM)
extern char __bss_start[], __bss_end[], __stack_top[];
extern char __heap_start[], __heap_end[];

void *memset(void *buf, char c, size_t n) {
    uint8_t *p = (uint8_t *)buf;
    while (n--) *p++ = c;
    return buf;
}
#endif

/* BLIMP's crt0 and linker script provide no heap symbols */
#if defined(ESP_PLATFORM) || defined(KOS_PLATFORM_BLIMP)
static union {
    max_align_t alignment;
    uint8_t bytes[16 * 1024];
} kernel_heap;
#endif

#if !defined(ESP_PLATFORM)
#endif

/* ---- demo tasks ---- */

#define STACK_SIZE 4096

static task_t  task_a, task_b, task_echo;
static uint8_t stack_a[STACK_SIZE], stack_b[STACK_SIZE], stack_echo[STACK_SIZE];

static void task_a_entry(void) {
    int* a;
    for (;;) {
        a = heap_malloc(10 * sizeof(int));
        uart_puts("[A] low priority\r\n");
        task_sleep(200);
        heap_free(a);
    }
}

static void task_b_entry(void) {
    for (;;) {
        uart_puts("[B] high priority\r\n");
        task_sleep(20);
    }
}

/* Waits for a line of console input and prints it back */
#define ECHO_PREFIX   "[echo] "
#define ECHO_LINE_MAX 64 /* including the NUL */

static void task_echo_entry(void) {
    /* The prefix, the line, "\r\n" and a NUL, printed with one call so
     * other tasks' output cannot split it */
    char  out[sizeof(ECHO_PREFIX) - 1 + ECHO_LINE_MAX + 2] = ECHO_PREFIX;
    char *line = out + sizeof(ECHO_PREFIX) - 1;
    for (;;) {
        size_t len = console_getline(line, ECHO_LINE_MAX);
        line[len]     = '\r';
        line[len + 1] = '\n';
        line[len + 2] = '\0';
        uart_puts(out);
    }
}

/* ---- kernel entry ---- */

#ifdef KOSBOP_TEST
extern void test_main(void);
#endif

#if defined(KOS_PLATFORM_ESP32C3)
/*
 * Disable ESP-IDF's watchdogs before transferring the CPU to this kernel:
 *   - RTC WDT      (RWDT)
 *   - Timer Group 0 and 1 WDTs (MWDT0/MWDT1)
 *   - Super WDT    (SWD)
 *
 * Each one is gated by a write-protect register; you write a magic key to
 * unlock, clear the config, then write any other value to re-lock.
 * Register layout: ESP32-C3 TRM "Watchdog Timers" / "RTC Controller".
 */
static inline void mmio_w(uint32_t addr, uint32_t val) {
    *(volatile uint32_t *)addr = val;
}
static void wdt_disable_all(void) {
    /* Timer Group 0 watchdog (MWDT0) */
    mmio_w(0x6001F064u, 0x50D83AA1u);   /* TIMG0_WDTWPROTECT  unlock     */
    mmio_w(0x6001F048u, 0x00000000u);   /* TIMG0_WDTCONFIG0   disable    */
    mmio_w(0x6001F064u, 0x00000000u);   /* re-lock                       */

    /* Timer Group 1 watchdog (MWDT1) */
    mmio_w(0x60020064u, 0x50D83AA1u);   /* TIMG1_WDTWPROTECT  unlock     */
    mmio_w(0x60020048u, 0x00000000u);   /* TIMG1_WDTCONFIG0   disable    */
    mmio_w(0x60020064u, 0x00000000u);   /* re-lock                       */

    /* RTC watchdog (RWDT) */
    mmio_w(0x600080A8u, 0x50D83AA1u);   /* RTC_CNTL_WDTWPROTECT unlock   */
    mmio_w(0x60008090u, 0x00000000u);   /* RTC_CNTL_WDTCONFIG0  disable  */
    mmio_w(0x600080A8u, 0x00000000u);   /* re-lock                       */

    /* Super watchdog (SWD): SET bit 31 (SWD_AUTO_FEED_EN) so it's
     * continuously fed in hardware. Read-modify-write — overwriting the
     * whole register would zero SWD_SIGNAL_WIDTH (bits 28:18) which the
     * ROM left configured. */
    mmio_w(0x600080B4u, 0x8F1D312Au);   /* RTC_CNTL_SWD_WPROTECT unlock  */
    *(volatile uint32_t *)0x600080B0u |= 1u << 31;
    mmio_w(0x600080B4u, 0x00000000u);   /* re-lock                       */
}
#endif

void kernel_main(void) {
#if defined(KOS_PLATFORM_ESP32C3)
    wdt_disable_all();
#endif

#if defined(ESP_PLATFORM)
    disable_machine_interrupts();
    disable_machine_interrupt_sources();
#elif !defined(KOS_PLATFORM_BLIMP) /* BLIMP's crt0 already cleared .bss */
    memset(__bss_start, 0, (size_t)__bss_end - (size_t)__bss_start);
#endif

#ifdef KOSBOP_TEST
    test_main(); /* never returns */
#endif

    uart_init();
    uart_puts("KOSBOP boot OK\r\n");

#if defined(KOS_PLATFORM_ESP32C3)
    write_mtvec((uint32_t)trap_vector_table);
#else
    write_mtvec((uint32_t)trap_entry);
#endif

#if defined(ESP_PLATFORM) || defined(KOS_PLATFORM_BLIMP)
    _init_heap(sizeof(kernel_heap.bytes), kernel_heap.bytes);
#else
    _init_heap((uintptr_t)__heap_end - (uintptr_t)__heap_start, __heap_start);
#endif
    timer_start();
    /* interrupts are enabled by each task's trampoline, not here */

    task_create(&task_a, task_a_entry, stack_a, STACK_SIZE, 1);
    task_create(&task_b, task_b_entry, stack_b, STACK_SIZE, 3);
    task_create(&task_echo, task_echo_entry, stack_echo, STACK_SIZE, 2);
    scheduler_add(&task_a);
    scheduler_add(&task_b);
    scheduler_add(&task_echo);

    scheduler_start(); /* never returns */
}

/* On BLIMP, crt0 sets up the stack and calls main() in kosbop.c instead */
#if !defined(ESP_PLATFORM) && !defined(KOS_PLATFORM_BLIMP)
__attribute__((section(".text.boot")))
__attribute__((naked))
void boot(void) {
    __asm__ __volatile__(
        "mv sp, %[stack_top]\n"
        "j kernel_main\n"
        :
        : [stack_top] "r" (__stack_top)
    );
}
#endif
