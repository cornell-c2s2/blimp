# BLIMP random program generator (rpg): survey and design

Phase 2 exploration. Goal: constrained-random programs that run on full BLIMP
and the ISS, with commit traces compared instruction by instruction.

## 1. Survey

| Generator | What it is | Fit for BLIMP |
|---|---|---|
| riscv-dv ([chipsalliance/riscv-dv](https://github.com/chipsalliance/riscv-dv)) | SystemVerilog/UVM class-based generator (plus a Python port, pygen). Emits a `.S` program, compiled with GCC, run on an ISS (Spike by default) and on the RTL, and compared through trace logs. `bare_program_mode` skips the privileged-mode setup, page tables and kernel code. | Most capable. But it is a large flow: UVM, the GCC toolchain, a per-core settings file, and Spike with commit logging. Its boot and trap code assumes CSRs BLIMP does not implement (BLIMP has 8). Trace comparison runs after the whole program, so the first mismatch is found offline. |
| AAPG ([aapg on PyPI](https://pypi.org/project/aapg/2.3.0/)) | Shakti/InCore Python tool. A config file selects instruction weights; `aapg gen --arch rv32` writes `build/out.asm`. Used as a generator plugin in RiVer Core with Spike as the reference. | Lighter, and the weighted-config idea fits well. Still a GCC + Spike + linker-script flow, and its output assumes a standard RISC-V environment (privilege setup, standard CSRs). |
| FORCE-RISCV ([openhwgroup/force-riscv](https://github.com/openhwgroup/force-riscv)) | C++ generation engine driven by Python test templates, with its own ISS. RV64 by default; RV32 is opt-in through a config (`config/riscv_rv32.config`); RV32G is listed in v0.9.0. | Most powerful at targeted sequences, and the heaviest. Aimed at RV64 application cores with virtual memory. Too much machinery for an in-order RV32IM core with a minimal CSR file. |

Sources for the tool facts: the repositories and pages linked above, plus
[riscv_asm_program_gen.sv (bare_program_mode)](https://foss-fpga-tools.googlesource.com/third_party/Surelog/+/2b38692156ff2742b1c4c94d3b93df97f2145e0c/SVIncCompil/Testcases/IbexGoogle/src/riscv_asm_program_gen.sv),
[DVCon paper on riscv-dv trace comparison](https://dvcon-proceedings.org/wp-content/uploads/1081.pdf),
[RiVer Core generator plugins](https://river-core.readthedocs.io/en/stable/generator_plugins.html),
and the [FORCE-RISCV releases page](https://github.com/openhwgroup/force-riscv/releases).

### What BLIMP already has

- **An in-process ISS** (`fl/`, FLProc) driven over DPI: `fl_reset`, `fl_init`,
  `fl_arch_trace`. It steps one instruction at a time and returns the same
  `arch_trace_t` the RTL publishes on `InstTraceNotif`.
- **An in-process assembler** (`asm/`, `assemble()` over DPI). Harnesses load
  programs with `h.asm(addr, "add x1, x2, x3")` and `h.data(addr, word)`. Branch
  and jump targets are absolute addresses.
- **Lockstep checking**: `check_traces()` compares every retired instruction,
  including trap events and CSR actions, so a mismatch is caught at the first
  instruction that differs.

### Recommendation: a small custom generator

Build a small Python generator that writes programs in BLIMP's assembler syntax.
Load them through the existing harness, with the ISS running in lockstep. Do not
adopt riscv-dv / AAPG / FORCE-RISCV directly.

- **No new toolchain or ISS.** It reuses the DPI assembler and FLProc, so the
  reference model is the same one every existing test trusts.
- **The ISA subset is small and exact** (RV32IM + Zicsr subset + ECALL/EBREAK/MRET).
  A custom generator emits only that; the big generators would need their boot
  and trap code trimmed to BLIMP's 8 CSRs.
- **The knobs are BLIMP-specific:**
  - register-pool size for rename pressure;
  - flush density, since every taken branch flushes at commit;
  - store/load mixes aimed at the store queue and forwarding;
  - the off-chip SRAM window.
- **First-mismatch reporting comes for free** with lockstep.

### Ideas worth borrowing

- **riscv-dv:**
  - reserved registers (a data base pointer, a loop counter) the random stream never writes;
  - directed *streams* (load/store bursts, loops, jump chains) mixed into the random stream;
  - a bounded-loop construct so programs always terminate.
- **AAPG:** instruction-category weights in a config, plus a seed, both reproducible from the command line.
- **riscv-dv's trace-compare CSV** (offline): a commit-trace log per run, so coverage can be computed after the fact.

## 2. Design

### Supported ISA subset and default weights

| Category | Instructions | Default weight |
|---|---|---|
| ALU reg-reg | add sub and or xor sll srl sra slt sltu | 25 |
| ALU immediate | addi andi ori xori slti sltiu slli srli srai | 20 |
| Upper immediate | lui auipc | 3 |
| Multiply | mul mulh mulhu mulhsu | 6 |
| Divide | div divu rem remu (divide by zero included) | 4 |
| Load | lb lh lw lbu lhu (naturally aligned) | 12 |
| Store | sb sh sw (naturally aligned) | 10 |
| Branch | beq bne blt bge bltu bgeu (forward targets) | 10 |
| Jump | jal (forward), auipc+jalr (forward) | 3 |
| CSR | csrrw/csrrs/csrrc(+i) on mscratch only | 2 |
| Trap | ecall (handler returns to mepc + 4) | 1 |

Weights are overridden with `--weight load=30 --weight branch=0` and so on.
Not generated: fence (no uop in UArch), interrupts, misaligned access (BLIMP raises
no access exceptions yet), and CSRs other than mscratch, because the trap handler
owns mepc/mcause/mtvec.

### Registers

- **Pool knob** (`--pool K`): destinations and sources come from K registers in
  x1..x27, plus x0 with `--x0-pct`. A small K means heavy reuse: many writers of
  the same register in flight, readers that depend on pending writers, and
  rename free-list pressure.
- **Reserved, never written by the random stream:**
  - x28: loop counter;
  - x29: handler scratch;
  - x30: data region base;
  - x31: SRAM window base.
- **Preamble:** every pool register is initialized with a random value, and the
  base registers are set with lui/addi.

### Memory

- **Code** starts at 0x0 (the reset PC).
- **Trap handler** at 0x7000; mtvec points to it.
- **Data region:** 4 KiB at 0x10000, every word initialized (random) in both the
  RTL memory and the ISS. Loads and stores use x30 + offset with natural
  alignment, so every access stays in the region.
- **SRAM window** (`--sram-pct`): a share of loads and stores use x31 =
  0x8000_0000, the future off-chip SRAM, with the same initialization and
  alignment rules.
- **Never touched:** the 0xF000_0000+ MMIO space, and 0xFFFF_FF00+ (simulation
  stats/exit).

### Control flow (always terminates)

- **Branches and jumps only go forward**, skipping 1..`--max-skip` instructions.
  The skipped instructions are ordinary random instructions, so a taken branch
  flushes real work.
- **Bounded loops** (`--loop-pct`): `addi x28, x0, n` ... body ...
  `addi x28, x28, -1; bne x28, x0, head`.
  - The body is random but cannot write x28.
  - Branches inside the body must land inside it.
  - Loops do not nest.
- Every taken branch and jump flushes at commit in BlimpV10, so the branch
  weight directly controls flush density. "Mispredicts" are just taken branches,
  since BLIMP predicts not-taken.
- **ecall:** the handler reads mepc, adds 4, writes mepc and returns with mret.

### End of test and signature

1. **Signature:** the program walks the data region (and the SRAM window, if
   used), loading every word into one register. Each load's value appears in
   the commit trace, so the ISS comparison checks the final memory contents.
   This catches lost, duplicated or wrong-path stores even when the random
   stream never reloaded that address.
2. **End:** the program then falls into uninitialized memory. The ISS stops
   (cannot fetch), which ends `check_traces()`. Every instruction up to that
   point has been compared.

### Command line

```
blimp_rpg.py --seed 7 --length 500 --pool 4 --x0-pct 5 \
             --weight branch=15 --loop-pct 10 --sram-pct 20 \
             --out prog.txt
```

Same seed and knobs, same program. The program file is plain text:
`asm <addr> <instruction>` and `data <addr> <word>` lines, plus `#` comments
recording the seed and knobs. It is easy to read and diff, and loaded at run
time, so one simulator build runs any number of programs.

### Running and comparing

`BlimpV10_rpg_test` (SystemVerilog, under `hw/top/test/BlimpV10_test/`) reads
`+prog=<file>`, loads it with `h.asm` / `h.data` (RTL memory and ISS), then steps
the ISS and the RTL in lockstep. On the first difference it prints:
- the instruction index;
- the PC;
- the disassembly from the program file;
- both traces;

and then stops. It also writes the commit trace to `+trace_out=<file>` for
offline coverage.

## 3. Prototype status

Implemented:
- `tools/rpg/blimp_rpg.py`: the generator;
- `tools/rpg/run_rpg.sh`: batch runner;
- `tools/rpg/rpg_coverage.py`: trace coverage;
- `hw/top/test/BlimpV10TestHarness.v` and `hw/top/test/BlimpV10_test/BlimpV10_rpg_test.v`.

Results:
- **300 runs** (150 seeds x 2 suites, 6 knob mixes) match the ISS. The suites are
  36 physical registers, and 33 physical registers with slower memory. The knob mixes
  are: default, x2-only reuse, branch-heavy, mul/div-heavy, memory-heavy with 50% SRAM
  window, and 3000-instruction programs.
- **Negative self-test:** `selftest_mismatch.txt` loads a word into the RTL memory only.
  The test reports the first mismatch at the expected retirement.

Limits of the prototype:
- **BlimpV10 publishes only the legacy trace fields** (pc, rd, data, write enable).
  Traps, mret and redirects are checked by retirement order and PC, not by the trap,
  cause and redirect fields. `+full_arch` enables the full comparison once V10 drives
  the arch payload.
- **Stores are checked through the end-of-test signature and later loads**, not when
  they reach memory. A memory-port monitor (store order and content against committed
  stores) is the next step for precise-exception checking.
- **The build uses Verilator** (`build-vl/`), because BlimpV10 does not compile under
  VCS yet (WritebackCommitUnitL5 uses `Ex_gnt` before declaring it).

## 4. Core-level coverage plan

**From the commit trace.** These are implemented in `rpg_coverage.py`; register values
are rebuilt from the trace:

| Coverpoint | Bins | Why |
|---|---|---|
| Instruction mix | each category | the weights actually produce every kind |
| RAW distance | 1, 2, 3-4, 5-8, 9+, no producer | short distances stress rename lookup and bypass; long ones the committed map |
| Branch outcome | each branch x taken / not | every taken branch flushes at commit in V10 |
| Jump kind | jal / jalr x link / x0 | link writes commit in the flush cycle (the `jal x1` recovery case) |
| Division corners | divide by zero, INT_MIN / -1, normal | spec-defined results that differ from a naive divider |
| Store byte lanes | sb lane 0-3, sh lane 0/2, sw | store-queue byte masks and forwarding merges |
| Load byte lanes | byte 0-3, half 0/2, word | load alignment and sign/zero extension |
| Memory window | data / SRAM window x load / store | the off-chip SRAM address range |
| Destination x0 | x0 / other | x0 never renamed |
| Back-to-back same destination | yes / no | rename reuse |
| Traps | ecall, mret | late-commit trap entry and return |
| Redirect cause | branch, jump, trap | flush sources |

**From microarchitectural monitors in the full core.** These are not visible in the
commit trace; they come from the rename / store-queue monitors and coverage classes:

| Coverpoint | Source |
|---|---|
| Free-list occupancy (empty, nearly empty, full) at rename and at each flush | rename monitor + `rename_coverage` (`cg_free`, `cg_flush`) |
| Flush depth: younger writers discarded (0, 1, 2-3, 4+) x cause | `rename_coverage.cg_flush` |
| RAW with 1 vs several pending writers; same-cycle writeback bypass | `rename_coverage.cg_raw` |
| Store-queue occupancy, forwarding hit kind (none / partial / full), squash position | store-queue coverage (`sq_coverage`) |
| Completed-store-buffer full while a store is at the ROB head | perf counter `n_store_block` / CSB monitor |
| Flush with a slow op in flight (div, load waiting on memory) | full-core monitor on execute-unit kill signals |
| Sequence-number wrap, ROB full | commit unit monitor |

**Known thin bin:** INT_MIN / -1 was hit only twice in 80 runs. A value-stream knob
(seed registers with 0x80000000 and -1 before div/rem) would make it routine.
