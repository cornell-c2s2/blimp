# Rename testbench: progress log

Branch: `dv/rename-tb` (from `dv/iss`). Work root: `hw/decode_issue/test/rename/`.

## How to run (VCS)

```sh
# Load VCS. If `module load synopsys/synopsys-vcs` does not update PATH in your
# shell, export the same variables the module sets:
export VCS_HOME=/opt/synopsys/vcs/V-2023.12-SP2-1
export PATH=$VCS_HOME/bin:$PATH
export SNPSLMD_LICENSE_FILE=<license server from `module show synopsys/synopsys-vcs`>

cd hw/decode_issue/test/rename/test_sv
make rename_test                 # compile (default NUM_PREGS=36)
make run TEST=test_x0 SEED=1     # run one test
make test_all                    # every test, every suite (33/36/64 pregs)
make coverage_reports            # URG report from the .vdb
```

## Status

| Milestone | State |
|---|---|
| 0. Branch, layout, PROGRESS.md | done |
| 1. Interface, transactions, model | done (compile-checked with a probe top) |
| 2. Driver (core emulator), monitor, scoreboard, coverage, env | done: compiles clean in VCS; test_random_reuse and test_random_flush pass (seed 1, N=36) |
| 3. Directed tests | done: 5 directed + 2 random, all pass on N=33/36/64 for seeds 1-5 (105 runs) |
| 4. Random tests, suites, Makefile flow, coverage report, mutation check | done: 8 tests x 3 suites pass for seeds 1-3; 11/11 injected RTL bugs caught; functional coverage 100% (N=36, 64), 88% (N=33, rest unreachable) |
| 5. README with test explanations and full-core notes | done |
| Phase 2.1 Survey + design (`tools/rpg/DESIGN.md`) | done: recommend a small custom generator on the existing DPI assembler + in-process ISS |
| Phase 2.2 BlimpV10 harness + rpg test top | done (`hw/top/test/BlimpV10TestHarness.v`, `BlimpV10_test/BlimpV10_rpg_test.v`, registered in tests.cmake) |
| Phase 2.3 Generator prototype (`tools/rpg/blimp_rpg.py`, `run_rpg.sh`), end-to-end run | done: 300 runs (150 seeds x 2 suites, 6 knob mixes) all match the ISS; negative self-test detects a mismatch |
| Phase 2.4 Core-level coverage plan and trace-based metrics | done: `rpg_coverage.py` (12 coverpoints, 63 bins, 100% on the default mix); plan in DESIGN.md section 4 |

## Open questions

- `module load synopsys/synopsys-vcs` did not update PATH in the agent shell; the
  Makefile falls back to `VCS_HOME`. The license variable must still come from the
  module (or be exported by hand).
- Code toggle coverage on RenameTable is low (55-82%) because the CompleteNotif /
  CommitNotif fields rename does not use (pc, wdata, seq_num) are tied to 0. Not a
  rename gap; noted in the README.

## Phase 2 blockers found and resolved

- The ISS did not compile (`fl/FLInst.cpp` called `get_uimm`, renamed to `get_zimm` by the
  csr asm commit). Fixed in its own commit (`f2f878f`).
- BlimpV8 / V9 / V9_csr tops no longer build after the exception-handler merge (ExQueue and
  ControlFlowUnitL6 now need squash/commit ports). Only BlimpV10 builds, and it had no test
  harness, so Phase 2 adds one. Repairing the older tops is an RTL-owner decision.

- BlimpV10 does not compile under VCS: `WritebackCommitUnitL5.v` uses `Ex_gnt` (line 148)
  before declaring it (line 155). Verilator accepts it. Left for the RTL owner (one-line move);
  the rpg test is built with the default Verilator flow in `build-vl/`.
- BlimpV10 drives only the legacy trace fields (pc, waddr, wdata, wen) of InstTraceNotif, not
  the expanded arch payload (trap, redirect, CSR action) that BlimpV9_csr publishes. The rpg
  test compares legacy fields by default; `+full_arch` compares everything once V10 drives it.

## Findings so far

- Mutation check found a real testbench gap: breaking one architectural register's
  rename-table entry (x20) went unnoticed because no test wrote x16..x31. Fixed with
  `test_all_registers` and a per-register coverage bin (`cg_rename.cp_dest_reg`).
- Coverage found two more stimulus gaps (ecall with 0 and 1 younger writers),
  closed with scenarios e) and f) in `test_flush_recovery`.
- No RTL bugs found in RenameTable / ArchitecturalRenameTable at unit level.
- rpg first batch found a generator bug, not an RTL bug: a branch could land on the jalr of an
  auipc+jalr pair, so programs jumped through a stale register and never ended. Fixed.
- No RTL mismatches against the ISS in 300 generated-program runs (legacy trace fields).

## Next step

All milestones done. Suggested next steps, in order:
1. RTL owner: move the `Ex_gnt` declaration in WritebackCommitUnitL5 above its first use
   (makes BlimpV10 build under VCS), and drive the arch trace payload in BlimpV10
   (then run rpg with `+full_arch`).
2. Hook the rename model/scoreboard/coverage into BlimpV10_rpg_test through a full-core
   monitor on `DIU.rename_table` (see rename README, "Reuse in a full-core environment").
3. rpg: value-stream knob for INT_MIN / -1, and a store-port monitor for precise-store checks.
4. Repair or retire the BlimpV8/V9/V9_csr tops broken by the exception-handler merge.
