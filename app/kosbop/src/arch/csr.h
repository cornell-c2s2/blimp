/*
 * Control and Status Registers: trap handling, enabling/disabling interrupts, context switching
 */

#pragma once
#include "types.h"

static inline void write_mtvec(uint32_t addr) {
#if defined(KOS_PLATFORM_ESP32C3)
    addr |= 1u;
#endif
    // cpu register mtvec
    __asm__ volatile("csrw mtvec, %0" :: "r"(addr));
}

static inline void enable_machine_interrupts(void) {
    // csrs = CSR set bits
    __asm__ volatile("csrs mstatus, %0" :: "r"(0x8));
}

static inline uint32_t machine_interrupts_enabled(void) {
    uint32_t mstatus;
    __asm__ volatile("csrr %0, mstatus" : "=r"(mstatus));
    return (mstatus & 0x8) != 0;
}

static inline uint32_t save_and_disable_machine_interrupts(void) {
    uint32_t mstatus;
    __asm__ volatile("csrrc %0, mstatus, %1"
                     : "=r"(mstatus)
                     : "r"(0x8)
                     : "memory");
    return mstatus & 0x8;
}

static inline void restore_machine_interrupts(uint32_t interrupt_state) {
    if (interrupt_state & 0x8) {
        __asm__ volatile("csrs mstatus, %0"
                         :: "r"(0x8)
                         : "memory");
    }
}

static inline void enable_timer_interrupt(void) {
    // mie = machine interrupt enable register
    __asm__ volatile("csrs mie, %0" :: "r"(1 << 7));
}

static inline void disable_machine_interrupts(void) {
    __asm__ volatile("csrc mstatus, %0" :: "r"(0x8));
}

static inline void disable_machine_interrupt_sources(void) {
#if defined(KOS_PLATFORM_ESP32C3) && defined(KOSBOP_ESP32C3_HARDWARE)
    *(volatile uint32_t *)0x600C2104u = 0;
#else
    __asm__ volatile("csrw mie, zero" ::: "memory");
#endif
}

static inline uint32_t read_mcause(void) {
    uint32_t x;
    __asm__ volatile("csrr %0, mcause" : "=r"(x));
    return x;
}

#if defined(KOS_PLATFORM_ESP32C3)
/*
 * NOTE: Earlier revisions exposed esp32c3_mtime / esp32c3_set_mtimecmp
 * here, claiming custom CSRs at 0x7E0..0x7E3. Espressif's RISC-V core
 * does NOT implement those CSRs — the writes were silently dropped or
 * wedged the chip in an interrupt storm, depending on what mip[7] was
 * doing. The actual machine timer on ESP32-C3 is the SYSTIMER
 * memory-mapped peripheral at 0x60023000 (see scheduler.c and TRM Ch.11).
 *
 * Don't add CSR-based timer helpers here without a corresponding TRM
 * citation; the previous comment referenced "TRM §1.9" which is the
 * Permission Memory System, unrelated to timers.
 */
#endif
