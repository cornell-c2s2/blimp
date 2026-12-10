# ========================================================================
# CMakeLists.txt
# ========================================================================
# Specifying the files to build the KOSBOP operating system

set(APP_FILES
  kosbop.c
  PARENT_SCOPE
)

set(SRC_FILES
  src/kernel/kernel.c
  src/kernel/heap.c
  src/kernel/trap.c
  src/kernel/task.c
  src/kernel/scheduler.c
  src/kernel/console.c
  src/drivers/uart.c
  src/arch/trap_entry.S
  src/arch/context.S
  PARENT_SCOPE
)

# KOSBOP is written in C23 for a freestanding RISC-V target, with includes
# relative to src/
set(APP_COMPILE_OPTIONS
  $<$<COMPILE_LANGUAGE:C>:-std=c2x>
  -ffreestanding
  -fno-stack-protector
  PARENT_SCOPE
)

set(APP_COMPILE_DEFINITIONS
  KOS_PLATFORM_BLIMP=1
  PARENT_SCOPE
)

set(APP_INCLUDE_DIRS
  ${CMAKE_CURRENT_SOURCE_DIR}/src
  PARENT_SCOPE
)

# Has RISC-V assembly and CSR accesses, so there is no native build
set(APP_NO_NATIVE
  TRUE
  PARENT_SCOPE
)
