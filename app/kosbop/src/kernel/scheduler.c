/*
 * Priority-based preemptive scheduler, tick counter, and sleep queue.
 * Ties go to task added first. Otherwise, highest priority READY task is scheduled.
 */
#include "scheduler.h"
#include "task.h"
#include "arch/csr.h"
#include "drivers/uart.h"

#define MAX_TASKS 8

static task_t *tasks[MAX_TASKS];
int     task_count  = 0;

task_t          *current_task = NULL;
volatile uint32_t tick_count  = 0;

extern void context_switch(task_t *prev, task_t *next);
extern void context_load(task_t *next);

void scheduler_add(task_t *t) {
    tasks[task_count++] = t;
}

void scheduler_start(void) {
    task_t *best = NULL;

    for (int i = 0; i < task_count; i++) {
        if (tasks[i]->state == TASK_READY) {
            if (best == NULL || tasks[i]->priority > best->priority) {
                best     = tasks[i];
            }
        }
    }
    if (best == NULL) {
        uart_puts("PANIC: no ready tasks\r\n");
        for (;;);
    }
    current_task = best;
    context_load(current_task); /* never returns */
}

/*
 * Pick the highest priority READY task and switch to it.
 * If no other task is ready, returns without switching.
 */
void schedule(void) {
    task_t *best = NULL;

    // samePriorityCount: number of best tasks with the same priority -1
    int samePriorityCount  = 0;

    // roundRobinCount: index of the current task in same priority array
    // static so that it survives function lifetime and goes to a different task each time the function is called
    static int roundRobinCount = 0;
    static task_t *samePriorityTasks[MAX_TASKS];

    // Loops through all the tasks
    for (int i = 0; i < task_count; i++) {
        // Skips tasks that are not ready
        if (tasks[i]->state == TASK_READY) {
            // If there's no best now, the first task automatically becomes the first best
            // If the task has a higher priority than the best task, then it becomes the best
            if (best == NULL || tasks[i]->priority > best->priority) {
                best     = tasks[i];
                // Resets the same priority array
                // The array only matters when there are multiple tasks that can be the best at the same time
                samePriorityCount  = 0;
                // The best task automatically becomes the first task in the same priority array
                samePriorityTasks[samePriorityCount++] = tasks[i];

            } 
            // The current task has the same priority as the best task
            else if (tasks[i]->priority == best->priority){
                // Add this task into the same priority array
                samePriorityTasks[samePriorityCount++] = tasks[i];
            }
        }
    }
    // no ready task found
    if (best == NULL) return;
    if (samePriorityCount == 0) return;

    best = samePriorityTasks[roundRobinCount % samePriorityCount];
    // Increments the round robin index so tasks with the same priority take turn
    roundRobinCount++;

    // already running the best task
    if (best == current_task) return;

    task_t *prev = current_task;
    // current_idx  = best_idx;
    current_task = best;
    context_switch(prev, current_task);
}

/*
 * Put the current task to sleep for `ticks` ticks (1 ms each).
 * Spins until tick_handler wakes us, opening interrupts between calls to
 * schedule(). Interrupts stay off while the task is marked sleeping and
 * inside schedule(): a tick between choosing the next task and switching
 * stacks would save this task's stack pointer into the wrong task.
 */
void task_sleep(uint32_t ticks) {
    /* The memory clobber in save_and_disable makes the compiler reread
     * state after the tick may have changed it */
    (void)save_and_disable_machine_interrupts();
    current_task->sleep_until = tick_count + ticks;
    current_task->state       = TASK_SLEEPING;

    while (current_task->state == TASK_SLEEPING) {
        schedule();
        enable_machine_interrupts();
        (void)save_and_disable_machine_interrupts();
    }
    enable_machine_interrupts();
}

void tick_handler(void) {
    tick_count++;

    for (int i = 0; i < task_count; i++) {
        if (tasks[i]->state == TASK_SLEEPING &&
            (int32_t)(tick_count - tasks[i]->sleep_until) >= 0) {
            tasks[i]->state = TASK_READY;
        }
    }

    schedule();
}

