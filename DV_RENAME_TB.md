# `dv/rename-tb`: rename-stage testbench and random programs for BLIMP

This branch adds three pieces of verification for BLIMP:

1. **A microarchitectural testbench for register renaming** (`RenameTable`), in
   `hw/decode_issue/test/rename/`.
2. **An architectural random-program test for the full core** (BlimpV10 against
   the ISS), in `tools/rpg/` and `hw/top/test/`.
3. **A full-core rename check**: the testbench from (1) watches the rename table
   inside BlimpV10, every cycle, while the random programs from (2) run.

It branched from `dv/iss` and has since merged `dv/iss` again, which brought in
`rtl/exception-handler` (late commit, traps, CSRs, store queue). Every result
below was rerun on 2026-12-18 on the merged branch, with VCS V-2023.12-SP2-1.

## Architectural vs microarchitectural verification

**Architectural verification** checks what software can see: after each
instruction retires, the program-visible state has to match the RISC-V spec. The
reference is the functional model (the ISS in `fl/`), which runs one instruction
at a time and knows nothing about pipelines. The RTL passes if it retires the same
instructions in the same order with the same results, however it gets there.
Changing the pipeline, as late commit does, should not change these results, so
the reference model does not change with the microarchitecture.

**Microarchitectural verification** checks how one block does its job: internal
state and timing that a program cannot see directly. Here the block is
`RenameTable`, and the checks are on the rename map, the free list, pending bits
and recovery after a flush, every cycle. The reference is a model of the block
itself, not of the ISA. It can catch bugs that a program never happens to expose,
such as a leaked physical register that only matters hundreds of instructions
later.

The two overlap but catch different bugs. A rename bug can pass every random
program and still fail the unit testbench, and a bug in another block (the ROB,
an execute unit) can only show up in the full-core test.

Microarchitectural checks can also run on the **full core**: monitors inside the
core watch a block's internal state while real programs run. That is what the
full-core rename check does. It catches what neither of the others can alone: a
rename bug that only happens with real pipeline timing, and that a program's
results don't reveal (or reveal only much later).

| | Architectural (rpg) | Microarchitectural, unit (Rename TB) | Microarchitectural, full core (rename check) |
|---|---|---|---|
| What is tested | the whole BlimpV10 core | `RenameTable` on its own | `RenameTable` inside BlimpV10 |
| Reference | ISS (`fl/`), stepped in lockstep | a SystemVerilog model of the rename table | the same rename model |
| Stimulus | random RV32IM programs | instruction streams driven straight onto the rename ports | the same random programs as the rpg |
| What is checked | each retired instruction: PC, register written, value written | every cycle: maps, free list, pending bits, recovery, stalls | the same per-cycle checks |
| Build | BLIMP CMake (VCS) | its own VCS Makefile | part of the rpg test (BLIMP CMake, VCS) |

## What is on the branch

| Commit | What |
|---|---|
| `2125f31` | Rename TB: work layout and progress log |
| `b23fba4` | Rename TB: interface, transaction classes, reference model |
| `a4d04f8` | Rename TB: class-based environment (generator, driver, monitor, scoreboard, coverage), random tests, VCS Makefile |
| `d88b7ea` | Rename TB: directed tests (back-to-back destination, RAW with several writers, x0, empty free list, flush recovery) |
| `c994b4d` | Rename TB: mutation check (11 injected bugs), all-registers sweep, extra coverage |
| `17ab429` | Rename TB: README (test catalog, checks, coverage, mutation results, notes for full-core reuse) |
| `f24e5c6` | ISS build fix for the assembler rename at that time |
| `e357f7c` | rpg: survey of riscv-dv, AAPG and FORCE-RISCV, and the generator design |
| `aa11ce5` | rpg: BlimpV10 test harness, lockstep test top, generator and batch runner |
| `da80630` | rpg: commit-trace coverage (`rpg_coverage.py`), coverage plan, README |
| merge | `dv/iss` into `dv/rename-tb` (late commit, traps, CSRs, store queue) |
| next commit | Full-core rename check in the rpg test; `BLIMP_LINT` CMake switch for VCS-only builds; `run_rpg.sh` defaults to the VCS build |

### Fixes in the merge commit

After the merge, nothing built. The merge commit includes three fixes:

1. `fl/FLInst.cpp`: `dv/iss` renamed the assembler helper back to `get_uimm`, so
   `FLInst::uimm()` calls `get_uimm` again. Without this the ISS does not compile.
2. `hw/top/test/BlimpV10TestHarness.v`: the merged BlimpV10 has two new interrupt
   inputs, `mtip` and `msip`. The harness connects the core with `.*` and did not
   declare them. They are now declared and tied to 0, as in `BlimpV10_sim.v`.
3. `.gitignore`: two entries had been joined into one line (`.DS_Storebuild-vl/`),
   so neither was ignored. They are split again.

## Microarchitectural: rename-stage testbench

Location: `hw/decode_issue/test/rename/`. Full details are in its `README.md`.

**Design under test.** `RenameTable` with `p_commit_recovery = 1`: the
speculative rename map, the free list, pending bits, and the
`ArchitecturalRenameTable` used to recover after a flush. The tests ran against
the merged RTL, so late-commit recovery is covered.

**Environment.** Class-based SystemVerilog. Each component runs its own task and
they communicate only through mailboxes, because rename has stalls, many
instructions in flight, frees that happen cycles later at commit, and flushes
that cancel a variable number of instructions.

- **Generator:** directed or random instruction streams. Random knobs are item
  count, register pool size and commit back-pressure.
- **Driver:** a small in-order core emulator. It presents renames and retries on
  stall, writes back out of order after a random latency, commits in order, and
  flushes when a branch, jump or ecall commits.
- **Monitor:** passive; publishes a state snapshot and the events of every cycle.
- **Model and scoreboard:** an untimed model of the maps, free list and in-flight
  writers. The scoreboard compares the DUT with it every cycle.
- **Coverage:** covergroups fed only from the monitor.

**Checks every cycle.**

- Free list, rename map, pending bits and architectural map equal the model.
- No leaked physical registers and no double frees.
- After a flush, the rename map equals the architectural map and nothing is
  pending.
- Renames stall only when they should; lookups return the youngest in-flight
  writer; writebacks and commits match in-flight instructions, in order.

**Tests.** Eight tests, each run with 33, 36 and 64 physical registers:

| Test | What it covers |
|---|---|
| `test_back_to_back_same_dest` | two writes to the same register with commits held |
| `test_raw_multi_writer` | up to three writers of one register in flight, then reads |
| `test_x0` | x0 as source and destination while the free list is empty |
| `test_free_list_empty` | rename stalls on an empty free list, then resumes |
| `test_flush_recovery` | six flushes (branch, ecall, `jal x1`) with different numbers of younger writers |
| `test_all_registers` | writes and reads every register x1 to x31, flushes, reads again |
| `test_random_reuse` | 2000 random instructions on a 4-register pool |
| `test_random_flush` | the same, plus random branches, jumps and ecalls |

**Testing the testbench.** `mutation_check.sh` injects 11 known bugs into a copy
of `RenameTable.v`, one at a time. All 11 are caught.

**Coverage** (from the README, before the merge): functional coverage is 100% with
36 and 64 registers and 88% with 33. The missing bins at 33 cannot happen with only
one spare register.

**Results on the merged branch:** 24 of 24 runs pass (8 tests × 3 sizes, seed 1).
No RTL bugs were found at unit level.

### How to run

```bash
module load synopsys/synopsys-vcs
source /opt/rh/gcc-toolset-13/enable
cd hw/decode_issue/test/rename/test_sv
make test_all SEED=1
```

Every line should say `PASS`. To run one test:

```bash
make run TEST=test_flush_recovery SEED=4 NUM_PREGS=36
```

To check that the testbench still catches the injected bugs:

```bash
./mutation_check.sh
```

## Architectural: random programs on the full core (rpg)

Locations: `tools/rpg/` (generator, batch runner, coverage),
`hw/top/test/BlimpV10TestHarness.v` and
`hw/top/test/BlimpV10_test/BlimpV10_rpg_test.v`. Design notes and the tool survey
are in `tools/rpg/DESIGN.md`.

**How it works.**

1. `blimp_rpg.py` writes a constrained-random RV32IM program in BLIMP's assembler
   syntax. Knobs include register pool size (rename pressure), category weights,
   bounded loops and the share of memory operations in the SRAM window. The same
   seed always gives the same program.
2. `BlimpV10_rpg_test` loads the program into both BlimpV10 and the ISS, then
   steps them in lockstep. At the first retired instruction that differs, it
   prints the instruction, both traces and the fields that differ, then stops.
3. `run_rpg.sh` runs a batch of seeds, each on two suites: 36 physical
   registers, and 33 physical registers with slower memory.
4. `rpg_coverage.py` reads the commit traces and reports coverage: instruction
   mix, RAW distance, branch outcomes, jump kinds, divide corner cases,
   load/store byte lanes, memory window, x0, back-to-back destinations, traps and
   flush causes.

**What is compared.** By default, each retired instruction's PC, destination
register, value written and write enable. Traps, `mret` and redirects are checked
through retirement order and PC. `+full_arch` would also compare trap, cause,
redirect and CSR fields, but BlimpV10 does not drive those fields yet (see Known
limits).

**Results on the merged branch.**

| Check | Result |
|---|---|
| Self-test (`selftest_mismatch.txt`, built to fail) | reports the mismatch at retirement 2, as expected |
| 40 random programs × 2 suites | 80 of 80 match the ISS |
| Commit-trace coverage | 62 of 63 bins (98.4%); the missing bin is divide overflow (`INT_MIN / -1`) |

Before the merge, 300 runs (150 seeds × 2 suites, 6 knob mixes) also matched the
ISS.

### How to run

```bash
module load synopsys/synopsys-vcs
source /opt/rh/gcc-toolset-13/enable
cmake -S . -B build -DCMAKE_Verilog_COMPILER_ID=VCS -DBLIMP_LINT=OFF
make -C build -j16 BlimpV10_rpg_test
build/BlimpV10_rpg_test +test-suite=1 +prog=tools/rpg/selftest_mismatch.txt
RPG_OUT=rpg_out tools/rpg/run_rpg.sh 1 40 --length 300 --pool 4 --sram-pct 20 --loop-pct 10
tools/rpg/rpg_coverage.py rpg_out
```

Run these from the repository root. What to expect:

- The self-test must print `FIRST MISMATCH at retirement 2 (fields: wdata)`.
- The batch must end with `runs passed 80, failed 0`. Each run also has to pass
  the full-core rename check (next section).
- `-DBLIMP_LINT=OFF` skips BLIMP's Verilator lint step, so the build uses only
  VCS. Without it, CMake needs `verilator_bin` on PATH.
- Each run prints about 10,000 assertion errors from the suite that is not
  selected (see Known limits). They do not affect pass or fail.

To run one program:

```bash
tools/rpg/blimp_rpg.py --seed 7 --length 300 --pool 4 --out p.txt
build/BlimpV10_rpg_test +test-suite=1 +prog=p.txt +trace_out=t.txt
```

## Full-core microarchitectural: rename check inside BlimpV10

Locations: `hw/decode_issue/test/rename/test_sv/core/rename_core_checker.sv`
and the wiring in `hw/top/test/BlimpV10_test/BlimpV10_rpg_test.v`.

**What it does.** While each rpg program runs, the rename testbench's monitor,
scoreboard, model and coverage watch `DIU.rename_table` inside BlimpV10 every
cycle. The classes are the unit testbench's, unchanged: they only consume
monitor transactions, so the only new code is what feeds `rename_if` from the
core. Every per-cycle check from the unit testbench applies: free list, rename
map, pending bits and architectural map against the model; no leaked registers
and no double frees; the rename map equals the architectural map after every
flush; renames stall only on an empty free list; lookups return the youngest
writer; writebacks and commits match in-flight instructions, in order. Any error
fails the run, even if every retirement matched the ISS.

**How the core is mapped onto `rename_if`.**

- **Rename attempt:** decode holds a valid instruction that is not being
  squashed, and it either issues (`X_xfer`) or is held only because no physical
  register is free. Instructions without a destination count as an x0 rename
  (the decoder gives them `waddr` 0), so their source lookups are checked too.
- **Writeback, commit:** `complete_notif` and `commit_notif` in BlimpV10.
- **Flush:** `recover` on the rename table. Squash input 2 (CSRFile: traps,
  `mret`, interrupts) counts as a trap; anything else counts as a branch or
  jump redirect.
- **State:** `free_list`, `rename_table[a]` and `art.architectural_rename_table`.

`+no_rename_check` turns it off.

**Testing the check.** Two bugs were injected into `RenameTable.v`, one at a
time, and the RTL was restored afterwards. Both were caught within a few cycles,
with the register named:

| Injected bug | First error |
|---|---|
| commit frees the new register instead of the old one | cycle 6: "P32 is free but the architectural map maps x30 to it" |
| flush recovery keeps pending bits | the cycle after the flush: "after flush: x12 still pending" |

**Results** (40 programs × 2 suites, 2026-12-18): 80 of 80 pass, 59.4 million
rename checks, 0 errors. Rename coverage per suite:

| Suite | free list | rename | RAW | flush |
|---|---|---|---|---|
| 36 registers | 100% | 80.6% | 100% | 70.8% |
| 33 registers | 85.0% | 81.5% | 83.3% | 72.9% |

The gaps are mostly in bins the generator does not aim at yet: every
architectural register as a destination (the default pool uses 4 registers),
and flushes with many younger writers. Raising `--pool` and the branch weight
should close most of them.

## Known limits and open items

1. **BlimpV10 does not drive the full architectural trace.** With `+full_arch`,
   every program fails at the first instruction because the RTL side of the
   expanded trace (trap, cause, redirect, CSR action, and write enable in that
   payload) is all zeros. Until V10 drives it, traps and redirects are checked
   only through retirement order and PC.
2. **VCS-only builds need `-DBLIMP_LINT=OFF`.** By default, `cmake/vlint.cmake`
   adds a Verilator lint step to every test target and stops configuring if it
   cannot find `verilator_bin`. The switch is new on this branch and defaults to
   `ON`, so other builds behave as before.
3. **Stores are checked indirectly**, through later loads and the end-of-test
   signature, not when they reach memory. A memory-port monitor is the next step.
4. **Divide overflow is rarely generated.** It is the one missing coverage bin. A
   knob that seeds registers with `0x80000000` and `-1` before div/rem would fix it.
5. **Older tops do not build.** BlimpV8, V9 and V9_csr no longer build after the
   exception-handler merge. Only BlimpV10 does. Fixing them is up to the RTL owners.
6. **The suite that is not selected is never reset.** Both rpg suites are in
   one binary and `+test-suite=` runs only one of them. The other core runs
   without a reset, and its RTL assertions print about 10,000 errors per run.
   This predates the rename check, and pass or fail does not depend on it.
7. **Some notes in the folder READMEs are older than the merge.** In particular,
   `tools/rpg/README.md` and `tools/rpg/DESIGN.md` say BlimpV10 only builds with
   Verilator; it now builds and passes with VCS. This file supersedes them where
   they disagree.

## Next steps

- Add full-core monitors for the ROB and the store queue, the same way as the
  rename check.
- Close the rename coverage gaps in the full core with rpg knob mixes (larger
  register pool, more branches).
- Have BlimpV10 drive the full architectural trace, then make `+full_arch` the default.
- Add directed full-core tests for interactions the unit testbench cannot see:
  writeback from a squashed slow instruction after a flush, ROB preg/ppreg at
  commit, and an empty free list together with a full ROB.
