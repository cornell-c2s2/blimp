# KOSBOP on BLIMP

[KOSBOP](https://github.com/cornell-c2s2/kosbop) is a small preemptive RV32 operating system. This folder runs its demo (a low-priority and a
high-priority task, each printing and sleeping) on BLIMP, scheduled by the CLINT timer interrupt.

## Build and run

Needs a processor with interrupts and a CLINT, such as V10.

```bash
make app-kosbop v10-sim
./v10-sim +elf=app/kosbop
```

It runs until stopped with Ctrl-C. The simulator manages about 100,000 cycles a second, so `[B]` prints about every 4 seconds and `[A]`
about every 40.

## Source

`src/` is a copy of KOSBOP's `src/` at commit `bdb1e57`, with a BLIMP platform added under `KOS_PLATFORM_BLIMP`:

| File | Change |
|---|---|
| `src/arch/platform.h` | Terminal and CLINT addresses, and the tick length in cycles (default 2,000) |
| `src/drivers/uart.c` | Prints through the simulator terminal |
| `src/kernel/kernel.c` | Uses a static heap, and skips KOSBOP's own boot and `.bss` clear, which BLIMP's `crt0` already does |
| `kosbop.c` | `main`, which hands over to the kernel |

The tick length can be changed with `-DTIMER_COUNTS_PER_SCHEDULER_TICK=<cycles>`. Below about 1,000 cycles, handling the tick leaves the
tasks little time to run.

To update from KOSBOP, copy its `src/` over this one and keep the `KOS_PLATFORM_BLIMP` branches above.
