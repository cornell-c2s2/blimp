# KOSBOP on BLIMP

[KOSBOP](https://github.com/cornell-c2s2/kosbop) is a small preemptive RV32 operating system. This folder runs a demo on BLIMP, scheduled
by the CLINT timer interrupt:

- `[A]` (low priority) and `[B]` (high priority) each print and sleep
- `[echo]` (between them) waits for a line typed into the terminal and prints it back

Typed input is read from the simulator's terminal without waiting ([CONSOLE_INPUT_DESIGN.md](../../CONSOLE_INPUT_DESIGN.md)).

## Build and run

Needs V10, whose simulator has the CLINT.

```bash
make app-kosbop v10-sim
./v10-sim +elf=app/kosbop
```

Type a line and press Enter: `[echo] <line>` appears while `[A]` and `[B]` keep printing. Stop with Ctrl-C.

- The simulator manages about 100,000 cycles a second, so `[B]` prints about twice a second and `[A]` about every 5 seconds.
- The terminal shows what you type as you type it, so task output can appear in the middle of a line being typed. The line KOSBOP receives is
  unaffected.
- Optional split screen: `BLIMP_TERMINAL_SPLIT=1 ./v10-sim +elf=app/kosbop` keeps the bottom row for typing (`> `) and scrolls the tasks'
  output above it, logging each line you enter as `> line`. It needs a terminal with scroll regions; it works in most standalone terminals
  but not in VS Code's.
- Input can also be piped: `printf 'hello\n' | ./v10-sim +elf=app/kosbop +timeout=600000`.

## Source

`src/` is a copy of KOSBOP's `src/` at commit `bdb1e57`, with a BLIMP platform added under `KOS_PLATFORM_BLIMP`:

| File | Change |
|---|---|
| `src/arch/platform.h` | Terminal (including the input registers) and CLINT addresses, and the tick length in cycles (default 2,000) |
| `src/drivers/uart.c` | Prints through the simulator terminal. `uart_try_getc` reads the terminal's input registers (also added for QEMU, and as a stub for the ESP32-C3). `uart_puts` prints a whole message with interrupts off, so other tasks cannot split it |
| `src/kernel/console.c` (new) | Line buffer for input, filled one character per timer tick |
| `src/kernel/trap.c` | Fills the console buffer on each timer tick |
| `src/kernel/kernel.c` | The echo task and shorter demo sleeps. Uses a static heap, and skips KOSBOP's own boot and `.bss` clear, which BLIMP's `crt0` already does |
| `src/kernel/scheduler.c` | `task_sleep` keeps interrupts off while it marks the task sleeping and inside `schedule()`. Before, a tick between choosing the next task and switching stacks could save one task's stack pointer into another |
| `kosbop.c` | `main`, which hands over to the kernel |

The tick length can be changed with `-DTIMER_COUNTS_PER_SCHEDULER_TICK=<cycles>`. Below about 1,000 cycles, handling the tick leaves the
tasks little time to run.

**One character per tick:** BLIMP sends a store to a device only after it commits, through a store buffer, so the store that removes a
character from the terminal can arrive some cycles later. Reading one character per tick leaves time for it to land. The terminal buffers
typed input, so nothing is lost while waiting.

To update from KOSBOP, copy its `src/` over this one and keep the changes above.
