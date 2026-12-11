/*
 * Timer tick source: timer_start() arms a TICK_HZ interrupt; timer_ack()
 * acknowledges it and re-arms the physical C3 one-shot alarm.
 */
#pragma once
#include "types.h"
#include "platform.h"
#include "csr.h"

#if defined(KOS_PLATFORM_ESP32C3)

/*
 * ESP32-C3 has no CLINT: SYSTIMER target 0 is routed through the interrupt
 * matrix to a CPU line. The core reports that line number as mcause, and
 * mie is ignored by the hardware (Espressif's QEMU only honours MEIE).
 */
#define TIMER_CPU_LINE        10u
#define TIMER_MCAUSE          TIMER_CPU_LINE

#define MMIO32(a)             (*(volatile uint32_t *)(a))

/* Interrupt matrix: maps peripheral sources to CPU lines (1-31) */
#define INTMATRIX_BASE              0x600C2000u

/* map register for SYSTIMER target 0 (source 37): write the CPU line it
 * should raise (1-31). 0 leaves the source unrouted. */
#define INTMATRIX_SYSTIMER_T0_MAP   (INTMATRIX_BASE + 4 * 37)

// bit n enables line n
#define INTMATRIX_CPU_ENABLE        (INTMATRIX_BASE + 0x104u) 

/* Bit n selects line n trigger type: 0 = level, 1 = edge. */
#define INTMATRIX_CPU_TYPE          (INTMATRIX_BASE + 0x108u)

/* Priority (0-7) of CPU line n; it must meet the configured threshold. */
#define INTMATRIX_CPU_PRI(n)        (INTMATRIX_BASE + 0x114u + 4u * (n))

/* minimum priority a line needs to interrupt the core. */
#define INTMATRIX_CPU_THRESH        (INTMATRIX_BASE + 0x194u)

#define SYSTIMER_BASE               0x60023000u

/* SYSTIMER Config
 * Bit 31 CLK_EN enables SYSTIMER clock 
 * Bit 30 UNIT0_WORK_EN starts counter unit 0
 * Bit 24 TARGET0_WORK_EN starts comparator 0 */
#define SYSTIMER_CONF               (SYSTIMER_BASE + 0x00u)
/* SYSTIMER operation register
* Bit 30 set to request snapshot
* Bit 29 indicates snapshot is ready
*
* Outputs current value of counter 0 as 64-bit split betweeen high and low registers
*/
#define SYSTIMER_UNIT0_OP       (SYSTIMER_BASE + 0x04u)
#define SYSTIMER_UNIT0_VALUE_HI (SYSTIMER_BASE + 0x40u)
#define SYSTIMER_UNIT0_VALUE_LO (SYSTIMER_BASE + 0x44u)

/* Comparator 0 config
 * Bit 30 1 for periodic mode, 0 for one-shot
 * Bit 31 selects unit 1 or 0
 * and bits 25:0 hold the period. Hardware uses one-shot and reloads the
 * absolute target on each interrupt, sim uses periodic (might wanna look into getting periodic to work on hardware)*/
#define SYSTIMER_TARGET0_CONF (SYSTIMER_BASE + 0x34u)
/* Absolute target value for comparator 0, split high and low*/
#define SYSTIMER_TARGET0_HI   (SYSTIMER_BASE + 0x1Cu)
#define SYSTIMER_TARGET0_LO   (SYSTIMER_BASE + 0x20u)


/* Writing 1 here latches the TARGET0_CONF period/target into the comparator */
#define SYSTIMER_COMP0_LOAD   (SYSTIMER_BASE + 0x50u)

/* Bit 0 lets comparator 0 assert its interrupt source */
#define SYSTIMER_INT_ENA      (SYSTIMER_BASE + 0x64u)

/* Write 1 to bit 0 to drop comparator 0's pending interrupt. */
#define SYSTIMER_INT_CLR      (SYSTIMER_BASE + 0x6Cu)

static inline uint64_t systimer_unit0_value(void) {
    MMIO32(SYSTIMER_UNIT0_OP) = 1u << 30;
    while ((MMIO32(SYSTIMER_UNIT0_OP) & (1u << 29)) == 0) {}
    uint32_t hi = MMIO32(SYSTIMER_UNIT0_VALUE_HI);
    uint32_t lo = MMIO32(SYSTIMER_UNIT0_VALUE_LO);
    return ((uint64_t)hi << 32) | lo;
}

static inline void timer_start(void) {
    // clean up before we start just to be sure
    MMIO32(SYSTIMER_INT_ENA) = 0; // disable SYSTIMER interrupts for now
    MMIO32(INTMATRIX_CPU_ENABLE) = 0; // disable all CPU interrupt lines for now
    MMIO32(INTMATRIX_CPU_TYPE) = 0; // set all CPU lines to level-triggered
    MMIO32(INTMATRIX_CPU_THRESH) = 0; // min priority to 0
    MMIO32(INTMATRIX_CPU_PRI(TIMER_CPU_LINE)) = 3; // set priority for timer CPU line, 3 is just some number
    MMIO32(INTMATRIX_SYSTIMER_T0_MAP) = TIMER_CPU_LINE; // map SYSTIMER target 0 to the timer CPU line

    MMIO32(SYSTIMER_CONF) |= (1u << 31) | (1u << 30); // enable clock and counter unit 0
    MMIO32(SYSTIMER_CONF) &= ~(1u << 24); // stop comparator 0 while reprogramming
#if defined(KOSBOP_ESP32C3_HARDWARE)
    MMIO32(SYSTIMER_TARGET0_CONF) = 0; // one-shot, counter unit 0
#else
    MMIO32(SYSTIMER_TARGET0_CONF) = (1u << 30) | TIMER_COUNTS_PER_SCHEDULER_TICK; // periodic, UNIT0, set delay
#endif
    // is this slower than periodic mode? probably
    // could I get periodic mode working on hw? no
    uint64_t first_target = systimer_unit0_value() + TIMER_COUNTS_PER_SCHEDULER_TICK;
    MMIO32(SYSTIMER_TARGET0_HI) = (uint32_t)(first_target >> 32);
    MMIO32(SYSTIMER_TARGET0_LO) = (uint32_t)first_target;

    MMIO32(SYSTIMER_COMP0_LOAD) = 1; // load the config
    MMIO32(SYSTIMER_CONF) |= 1u << 24; // start comparator 0
    MMIO32(SYSTIMER_INT_CLR) = 1; // clear any pending interrupt
    MMIO32(SYSTIMER_INT_ENA) = 1; // enable SYSTIMER interrupts
    MMIO32(INTMATRIX_CPU_ENABLE) = 1u << TIMER_CPU_LINE; // enable timer CPU line
#if !defined(KOSBOP_ESP32C3_HARDWARE)
    __asm__ volatile("csrs mie, %0" :: "r"(1u << 11)); // enable external interrupts on sim (why is it different?)
#endif
}

static inline void timer_ack(void) {
    MMIO32(SYSTIMER_INT_CLR) = 1; // clear interrupt
#if defined(KOSBOP_ESP32C3_HARDWARE)
    MMIO32(SYSTIMER_CONF) &= ~(1u << 24); // stop comparator
    uint64_t next_target = systimer_unit0_value() + TIMER_COUNTS_PER_SCHEDULER_TICK;
    MMIO32(SYSTIMER_TARGET0_HI) = (uint32_t)(next_target >> 32);
    MMIO32(SYSTIMER_TARGET0_LO) = (uint32_t)next_target;
    MMIO32(SYSTIMER_COMP0_LOAD) = 1;
    MMIO32(SYSTIMER_CONF) |= 1u << 24;
#endif
}

#else

#define TIMER_MCAUSE 7u

static inline void timer_start(void) {
    CLINT_MTIMECMP = CLINT_MTIME + TIMER_COUNTS_PER_SCHEDULER_TICK;
    enable_timer_interrupt();
}

static inline void timer_ack(void) {
    CLINT_MTIMECMP = CLINT_MTIME + TIMER_COUNTS_PER_SCHEDULER_TICK;
}

#endif
