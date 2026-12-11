/*
 * Platform memory contract: ROM_BASE, RAM_BASE, UART0_BASE, TIMER_BASE, sizes,
 * and timing constants from the MVP spec. -- source of truth, update here
 */
#pragma once
#include "types.h"

#if defined(KOS_PLATFORM_ESP32C3)

/* ── ESP32-C3 memory map ─────────────────────────────────────────────────── */
#define ROM_BASE    0x40000000u          /* Internal ROM */
#define RAM_BASE    0x3FC80000u          /* Internal SRAM (DRAM) */
#define RAM_SIZE    0x00050000u          /* 320 KB */

/* UART0: 0x60000000 */
#define UART0_BASE  0x60000000u

/*
 * ESP32-C3 has no CLINT and no usable mtime/mtimecmp CSRs. The tick is
 * SYSTIMER target 0 (16 MHz, XTAL/2.5) routed through the Interrupt Matrix;
 * see arch/timer.h.
 */
#define TIMER_FREQ_HZ   16000000u   // 16 MHz
#define TICK_HZ         1000u
#define TIMER_COUNTS_PER_SCHEDULER_TICK (TIMER_FREQ_HZ / TICK_HZ)

#elif defined(KOS_PLATFORM_BLIMP)

/* ── BLIMP V10 simulator memory map ──────────────────────────────────────── */
/* Simulator terminal (fl/peripherals/FLTerminal.cpp): a word store to
 * UART0_BASE prints one character. Input is read with TERM_RX_PEEK, which
 * never waits, and removed with a store to TERM_RX_POP */
#define UART0_BASE    0xF0000000u
#define TERM_RX_PEEK  0xF000000Cu
#define TERM_RX_POP   0xF0000010u
#define CLINT_BASE    0xF1000000u   /* Core Local Interruptor */

/* CLINT MMIO (M-mode timer) */
#define CLINT_MTIME     (*(volatile uint64_t *)(CLINT_BASE + 0xBFF8))
#define CLINT_MTIMECMP  (*(volatile uint64_t *)(CLINT_BASE + 0x4000))

/* mtime counts core clock cycles. A tick costs 400-1000 cycles to handle,
 * so much shorter ticks leave the tasks little time to run */
#ifndef TIMER_COUNTS_PER_SCHEDULER_TICK
#define TIMER_COUNTS_PER_SCHEDULER_TICK 2000u
#endif

#else

/* ── QEMU virt memory map ────────────────────────────────────────────────── */
#define ROM_BASE    0x00000000u
#define RAM_BASE    0x80000000u
#define RAM_SIZE    0x00008000u   /* 32 KB */

#define UART0_BASE  0x10000000u
#define CLINT_BASE  0x02000000u   /* Core Local Interruptor */

/* CLINT MMIO (M-mode timer) */
#define CLINT_MTIME     (*(volatile uint64_t *)(CLINT_BASE + 0xBFF8))
#define CLINT_MTIMECMP  (*(volatile uint64_t *)(CLINT_BASE + 0x4000))

/* RISC-V timer frequency on QEMU virt */
#define TIMER_FREQ_HZ   10000000u   // 10 MHz
#define TICK_HZ         1000u
#define TIMER_COUNTS_PER_SCHEDULER_TICK (TIMER_FREQ_HZ / TICK_HZ)

#endif
