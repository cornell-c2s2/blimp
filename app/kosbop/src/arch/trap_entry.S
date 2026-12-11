.section .text
.global trap_entry
.global trap_vector_table

.balign 0x100
.option push
.option norvc
trap_vector_table:
    j trap_entry
.rept 31
    j trap_entry
.endr
.option pop

.align 4                      # mtvec requires 4-byte alignment

# Frame layout (33 slots, growing down):
#   slot  0      x1  (ra)
#   slot  1      x3  (gp)
#   slot  2      x4  (tp)
#   slot  3      x5  (t0)
#   slots 4-29   x6-x31
#   slot 30      original x2 (sp before trap_entry decremented it)
#   slot 31      mepc
#   slot 32      mstatus

trap_entry:
    addi sp, sp, -(33*4)

    # save GPRs (x1, x3-x31), skipping x2 (sp)
    sw   x1,   0*4(sp)
    sw   x3,   1*4(sp)
    sw   x4,   2*4(sp)
    sw   x5,   3*4(sp)
    sw   x6,   4*4(sp)
    sw   x7,   5*4(sp)
    sw   x8,   6*4(sp)
    sw   x9,   7*4(sp)
    sw   x10,  8*4(sp)
    sw   x11,  9*4(sp)
    sw   x12, 10*4(sp)
    sw   x13, 11*4(sp)
    sw   x14, 12*4(sp)
    sw   x15, 13*4(sp)
    sw   x16, 14*4(sp)
    sw   x17, 15*4(sp)
    sw   x18, 16*4(sp)
    sw   x19, 17*4(sp)
    sw   x20, 18*4(sp)
    sw   x21, 19*4(sp)
    sw   x22, 20*4(sp)
    sw   x23, 21*4(sp)
    sw   x24, 22*4(sp)
    sw   x25, 23*4(sp)
    sw   x26, 24*4(sp)
    sw   x27, 25*4(sp)
    sw   x28, 26*4(sp)
    sw   x29, 27*4(sp)
    sw   x30, 28*4(sp)
    sw   x31, 29*4(sp)

    # save original sp (x2) — its value before this function decremented it
    addi t0, sp, 33*4
    sw   t0,  30*4(sp)

    # save mepc and mstatus so nested timer fires don't corrupt them
    csrr t0, mepc
    sw   t0,  31*4(sp)
    csrr t0, mstatus
    sw   t0,  32*4(sp)

    call trap_handler

    # restore GPRs except x5 (t0) and x2 (sp) — needed as scratch for CSR restore
    lw   x1,   0*4(sp)
    lw   x3,   1*4(sp)
    lw   x4,   2*4(sp)
    # skip x5 (slot 3) — used as scratch below
    lw   x6,   4*4(sp)
    lw   x7,   5*4(sp)
    lw   x8,   6*4(sp)
    lw   x9,   7*4(sp)
    lw   x10,  8*4(sp)
    lw   x11,  9*4(sp)
    lw   x12, 10*4(sp)
    lw   x13, 11*4(sp)
    lw   x14, 12*4(sp)
    lw   x15, 13*4(sp)
    lw   x16, 14*4(sp)
    lw   x17, 15*4(sp)
    lw   x18, 16*4(sp)
    lw   x19, 17*4(sp)
    lw   x20, 18*4(sp)
    lw   x21, 19*4(sp)
    lw   x22, 20*4(sp)
    lw   x23, 21*4(sp)
    lw   x24, 22*4(sp)
    lw   x25, 23*4(sp)
    lw   x26, 24*4(sp)
    lw   x27, 25*4(sp)
    lw   x28, 26*4(sp)
    lw   x29, 27*4(sp)
    lw   x30, 28*4(sp)
    lw   x31, 29*4(sp)

    # restore mepc and mstatus using t0 (x5) as scratch
    lw   x5,  31*4(sp)
    csrw mepc, x5
    lw   x5,  32*4(sp)
    csrw mstatus, x5

    # restore t0 (x5) and sp last
    lw   x5,   3*4(sp)
    lw   x2,  30*4(sp)

    mret
