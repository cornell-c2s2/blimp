/*
 * Task struct and task_create API.
 */
#pragma once
#include "types.h"

typedef enum {
    TASK_READY    = 0,
    TASK_SLEEPING = 1,
} task_state_t;

typedef struct task {
    uint32_t    *sp;            /* saved stack pointer (must be first field) */
    task_state_t state;
    uint32_t     sleep_until;   /* tick count at which to wake */
    void        (*entry)(void); /* entry function (used by trampoline) */
    uint8_t      priority;  /* priority field*/
} task_t;

void task_create(task_t *task, void (*entry)(void), uint8_t *stack, size_t stack_size, uint8_t priority);
