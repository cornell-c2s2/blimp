/*
 * Scheduler API: priority queue, tick handler, task sleep.
 */
#pragma once
#include "task.h"

extern task_t          *current_task; /* currently running task */
extern volatile uint32_t tick_count;  /* global tick counter */

void scheduler_add(task_t *t);
void scheduler_start(void);     /* load first task and begin; never returns */
void schedule(void);            /* pick and switch to next READY task */
void task_sleep(uint32_t ticks); /* in ms*/
void tick_handler(void);        /* called from trap handler on each timer tick */
