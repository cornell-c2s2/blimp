.section .text
.global context_switch
.global context_load

# context_switch(task_t *prev [a0], task_t *next [a1])
#
# Saves callee-saved registers (ra, s0-s11) onto the current stack,
# stores sp into prev->sp (offset 0), loads sp from next->sp,
# restores callee-saved registers, and returns into the next task.
#
# Stack frame layout (growing down):
#   sp+ 0: ra
#   sp+ 4: s0
#   sp+ 8: s1
#   ...
#   sp+48: s11
context_switch: 
    addi sp, sp, -(13*4)
    sw   ra,   0*4(sp)
    sw   s0,   1*4(sp)
    sw   s1,   2*4(sp)
    sw   s2,   3*4(sp)
    sw   s3,   4*4(sp)
    sw   s4,   5*4(sp)
    sw   s5,   6*4(sp)
    sw   s6,   7*4(sp)
    sw   s7,   8*4(sp)
    sw   s8,   9*4(sp)
    sw   s9,  10*4(sp)
    sw   s10, 11*4(sp)
    sw   s11, 12*4(sp)

    sw   sp, 0(a0)          /* prev->sp = sp  (task_t.sp is at offset 0) */
    lw   sp, 0(a1)          /* sp = next->sp */

    lw   ra,   0*4(sp)
    lw   s0,   1*4(sp)
    lw   s1,   2*4(sp)
    lw   s2,   3*4(sp)
    lw   s3,   4*4(sp)
    lw   s4,   5*4(sp)
    lw   s5,   6*4(sp)
    lw   s6,   7*4(sp)
    lw   s7,   8*4(sp)
    lw   s8,   9*4(sp)
    lw   s9,  10*4(sp)
    lw   s10, 11*4(sp)
    lw   s11, 12*4(sp)
    addi sp, sp, 13*4
    ret

# context_load(task_t *next [a0])
#
# Loads the first task's context without saving the current context.
# Used by scheduler_start to begin execution of the very first task.
context_load:
    lw   sp, 0(a0)          /* sp = next->sp */

    lw   ra,   0*4(sp)
    lw   s0,   1*4(sp)
    lw   s1,   2*4(sp)
    lw   s2,   3*4(sp)
    lw   s3,   4*4(sp)
    lw   s4,   5*4(sp)
    lw   s5,   6*4(sp)
    lw   s6,   7*4(sp)
    lw   s7,   8*4(sp)
    lw   s8,   9*4(sp)
    lw   s9,  10*4(sp)
    lw   s10, 11*4(sp)
    lw   s11, 12*4(sp)
    addi sp, sp, 13*4
    ret
