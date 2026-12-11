/*
 * Task creation: initialize a task's stack frame for context_switch.
 */
#include "task.h"
#include "arch/csr.h"
#include "scheduler.h"

/* Number of registers saved in a context-switch frame: ra, s0-s11 */
#define CTX_REGS 13

/*
 * Every new task starts here instead of jumping directly to its entry point.
 * This lets us re-enable machine interrupts before entering user code,
 * which is necessary when a new task is first resumed from within a trap
 * (where interrupts are automatically disabled by the hardware).
 */
static void task_trampoline(void) {
    enable_machine_interrupts();
    current_task->entry();
    /* tasks should never return, but halt if they do */
    for (;;);
}

void task_create(task_t *task, void (*entry)(void), uint8_t *stack, size_t stack_size, uint8_t priority) {
    uint32_t *sp = (uint32_t *)(stack + stack_size);

    /* push initial context-switch frame: ra=trampoline, s0-s11=0 */
    sp -= CTX_REGS;
    for (int i = 0; i < CTX_REGS; i++) sp[i] = 0;
    sp[0] = (uint32_t)task_trampoline; /* ra */

    task->sp          = sp;
    task->state       = TASK_READY;
    task->sleep_until = 0;
    task->entry       = entry;
    task->priority    = priority;
}
