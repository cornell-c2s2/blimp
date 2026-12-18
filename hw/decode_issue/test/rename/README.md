# Rename stage testbench

Class-based SystemVerilog testbench for BLIMP's register renaming:
`RenameTable` (speculative map + free list) with `p_commit_recovery = 1`, which
also contains the `ArchitecturalRenameTable` used for flush recovery.

Results on branch `dv/rename-tb` (VCS V-2023.12-SP2-1):

- 8 tests x 3 suites (33, 36, 64 physical registers), seeds 1 to 3: all pass.
- Mutation check: 11 of 11 injected RTL bugs caught.
- Functional coverage: 100% for 36 and 64 registers; 88% for 33 (remaining bins
  are unreachable with one spare register, see Coverage).
- No RTL bugs found at unit level.

## How to run

```sh
# VCS: `module load synopsys/synopsys-vcs`. If that does not put vcs on PATH,
# the Makefile falls back to VCS_HOME; the license variable
# (SNPSLMD_LICENSE_FILE) must still be set as the module sets it.
cd hw/decode_issue/test/rename/test_sv

make rename_test NUM_PREGS=36                 # compile one suite
make run TEST=test_flush_recovery SEED=4      # run one test (log: run_<test>_N<n>_s<seed>.log)
make run TEST=test_random_flush ARGS="+items=10000 +pool=6 +stall=50"
make test_all SEED=1                          # every test on every suite
make coverage_reports                         # URG: simv_rename_test_N<n>.rpt/
./mutation_check.sh                           # does the bench catch known bugs?
```

Same seed, same run: every random choice comes from the seed (`+seed=`), so a
failing seed reproduces exactly.

## Layout

```
rename/
  PROGRESS.md                 milestone log, open questions, next step
  README.md                   this file
  test_sv/
    Makefile                  VCS flow (compile, run, test_all, coverage_reports, clean)
    modules.f                 package, interface, RTL, test_top
    rename_if.sv              the one interface (+ mon_cb clocking block)
    rename_test.sv            test_top: clock, reset, DUT, probes, test object
    mutation_check.sh         injects bugs into a copy of the RTL
    package/rename_pkg.sv     all classes are included here
    components/               txn, model, generator, driver, monitor,
                              scoreboard, coverage, env
    tests/                    base test, directed tests, random tests
```

## Architecture

```
            +-----------+  gen2drv  +--------+        +-----------+
  test ---> | generator | --------> | driver | =====> |    DUT    |
            +-----------+  mailbox  +--------+  vif   +-----------+
                                                          |  vif (mon_cb)
                                                      +---------+
                                    mon2sb mailbox <--| monitor |--> mon2cov mailbox
                                         |            +---------+          |
                                  +------------+                     +----------+
                                  | scoreboard |--calls--> model     | coverage |
                                  +------------+                     +----------+
```

Unlike the DV handbook's lockstep driver -> model -> monitor -> scoreboard flow,
every component here is a class with its own `run()` task, started by the env with
`fork ... join_none`. They only talk through transactions in mailboxes. That is
needed because rename has stalls, many instructions in flight, frees that happen
cycles later at commit, and flushes that cancel a variable number of
instructions.

| Class | Role |
|---|---|
| `rename_item` | Stimulus: one instruction (dest, two sources, writeback latency, flush cause) or a control item (hold commits, idle, drain). |
| `rename_generator` | Builds the stream (directed `add_instr`, `add_ctrl`; random `add_random` with knobs) and sends it to the driver. |
| `rename_driver` | A small in-order core emulator: presents renames and retries on stall, writes back out of order after each item's latency, commits in order, asserts `recover` when a flushing instruction commits and discards everything younger. |
| `rename_monitor` | Passive. Each cycle publishes a state snapshot, then any complete, commit, flush, rename or stall, then a cycle-end marker. |
| `rename_model` | Untimed model: speculative map, architectural map, free list, pending bits, in-flight writers. It never sees pins. |
| `rename_scoreboard` | Per cycle: compares the DUT state with the model, checks invariants, checks outputs against the model, then applies the events to the model. Keeps an event log for directed tests. |
| `rename_coverage` | Covergroups sampled from monitor transactions only. |
| `rename_env` | Builds and connects everything; defines the end condition. |
| `rename_base_test` | `configure()`, `build_stimulus()`, `check_scenario()`; picked with `+TEST=`. |

**End condition.** The generator has sent N items. The driver reports every
instruction committed or flushed and nothing in flight. Both mailboxes are
empty. Then the scoreboard checks its model has nothing in flight and every
spare register is free, and the env checks that the driver's counts (fetched,
renamed, stalls) match what the monitor saw. So nothing is lost or duplicated.

## Checks

Every cycle, on the DUT state (through probes in test_top):

- Free list, rename table, pending bits and architectural map equal the model.
- **No leaked registers:** free + 31 committed mappings + in-flight writers ==
  P1..P(N-1).
- **No double frees:** no register is free while either map uses it; no register
  is mapped twice in either map.
- **After a flush:** rename table == ArchitecturalRenameTable and nothing is
  pending (checked the cycle after every flush).

Every event:

- **Rename:** accepted or stalled as expected (stall only on an empty free list or
  during a flush). The chosen register is free and is the lowest free one (the
  RTL's priority encoder; `strict_alloc = 0` relaxes this to "any free one"). The
  previous mapping is correct. x0 gets P0 and changes nothing.
- **Lookups:** map to the youngest in-flight writer (or the committed register);
  pending is correct, including the same-cycle writeback bypass; x0 is P0 and
  never pending.
- **Writeback:** belongs to an in-flight instruction (no stale or spurious
  writeback), and happens only once.
- **Commit:** matches the oldest in-flight writer (in order, correct preg and
  ppreg), only after writeback, and never frees a register that is already free.

Committed results against the ISS are a full-core check (see below); this
unit has no data path.

## Tests

Every test has a comment block in `tests/` with what it does, the bug it would
catch (a concrete example) and the expected result. Each test also checks that
its scenario actually happened, so it cannot pass without reaching its corner
case.

| Test | What it does | Bug it would catch (example) |
|---|---|---|
| `test_back_to_back_same_dest` | `add x5` twice with commits held, then read x5 | Commit frees the new register (`commit.preg`) instead of the old one: A's register goes back on the free list while B still needs to free it, then gets double freed. |
| `test_raw_multi_writer` | Up to 3 writers of x7 in flight; a reader right away and one after the youngest writes back | Lookup returns the committed mapping or the oldest writer, so the reader uses a stale value. |
| `test_x0` | x0 as destination and source while the free list is empty | x0 waits for a free register (stalls behind held commits), or takes one and leaks it on every `nop`. |
| `test_free_list_empty` | S+3 writers with commits held, so rename stalls, then resumes | No stall on an empty free list, so a rename gets P0; or a stalled instruction is dropped instead of retried. |
| `test_flush_recovery` | Six flushes: branch / ecall / `jal x1` / branch / ecall / ecall with 3, 2, 2, 0, 0, 1 younger writers (fewer when spare registers run out) | Recovery uses the architectural map from before this cycle's commit: `jal x1` would restore x1 to its old register and leak the jump's own. |
| `test_all_registers` | Writes and reads every x1..x31, flushes, reads again | A wiring bug in one register's table entry. Found by the mutation check: breaking only x20 passed every other test. |
| `test_random_reuse` | 2000 random instructions on x1..x4 (+x0), random latency and commit backpressure | Anything in allocate / lookup / free under heavy reuse and repeated empty free lists. |
| `test_random_flush` | Same, plus random branches, jumps that write rd, and ecalls | Recovery bugs that need a particular mix (flush while empty, flush with a writeback or rename in the same cycle). |

Random knobs: `+items=`, `+pool=`, `+stall=` (see `tests/rename_random_tests.svh`).

## Mutation check (testing the testbench)

`mutation_check.sh` copies `RenameTable.v`, injects one bug at a time, rebuilds
and runs every test. All 11 are caught:

| Mutant | Caught by |
|---|---|
| commit frees the new register | 7 tests |
| x0 needs a free register | x0, both random |
| no stall when the free list is empty | x0, free list empty, both random, all registers |
| no same-cycle writeback bypass on lookup | both random (needs exact timing; see coverage bin `cg_raw.cp_bypass`) |
| writeback never clears pending | all 8 |
| recovery keeps pending bits | flush recovery, random flush |
| recovery ignores the commit in the flush cycle | flush recovery, random flush |
| recovery does not rebuild the free list | flush recovery, random flush, all registers |
| lookup uses the committed map | 7 tests |
| x20's table entry never updates | all registers (it survived before that test existed) |
| commit never frees | 7 tests |

## Coverage

Covergroups (in `components/rename_coverage.svh`):

- `cg_free`: free list empty / nearly empty / mid / full, crossed with stall. Stalls with a
  non-empty free list are excluded with `ignore_bins`, since the scoreboard
  already treats them as an error.
- `cg_rename`: x0 as destination, x0 as source, back-to-back same destination,
  every architectural register used as a destination.
- `cg_raw`: source lookups with 0, 1 or 2+ pending writers; same-cycle bypass.
- `cg_flush`: cause (branch / ecall) x younger writers (0, 1, 2-3, 4+); jump
  that writes rd in the flush cycle; rename blocked by the flush; free list empty at the flush.

Results (seeds 1 to 3, all tests):

| Suite | Functional | RenameTable line / cond / toggle / branch |
|---|---|---|
| N=33 | 88% | 96 / 87 / 56 / 95 |
| N=36 | 100% | 96 / 87 / 67 / 95 |
| N=64 | 100% | 95 / 90 / 82 / 93 |

- N=33 has one spare register, so flushes with 2+ younger writers and a "mid"
  free list cannot happen; those bins stay empty by construction.
- Most missed code lines are the RTL `trace()` debug function and the
  `SYNTHESIS` branch.
- Toggle coverage is low because the CompleteNotif / CommitNotif fields rename
  does not use (pc, wdata, seq_num) are tied to 0 here.

## Reuse in a full-core environment

**Implemented** as the full-core rename check:
`test_sv/core/rename_core_checker.sv` runs the monitor, scoreboard and coverage
below inside `BlimpV10_rpg_test`, fed from BlimpV10's hierarchy (wiring in
`hw/top/test/BlimpV10_test/BlimpV10_rpg_test.v`). Results are in
`DV_RENAME_TB.md` at the repo root. The notes below are the design it follows.

`rename_model`, `rename_scoreboard` and `rename_coverage` only consume
`rename_mon_txn` objects. They never see the stimulus, so they work unchanged
when BLIMP runs a generated program. To hook them up, write a full-core
monitor that publishes the same transactions from inside BlimpV10:

- **Instance:** `DIU.rename_table` in `BlimpV10` (DecodeIssueUnitL7). State probes:
  `free_list`, `rename_table[a].preg/.pending`, `art.architectural_rename_table`.
- **Rename / stall:** in DecodeIssueUnitL7, `alloc_en` already includes
  `alloc_rdy`, so a stall never shows up as `alloc_en && !alloc_rdy`. Detect it as
  "decode holds a valid instruction with a destination and `alloc_rdy` is low".
- **Complete / commit:** the `complete` and `commit` notifications into the DIU.
  Writebacks to P0 are ignored by the scoreboard.
- **Flush cause:** which squash arbiter input won (`squash_arb_notif[2]` is the
  CSR file / trap, `[3]` is the commit-time branch redirect).
- **Knobs:** keep `strict_alloc = 1` (same allocator). Leave the driver and
  generator out.

### Interactions the full-core tests should cover

These cannot be seen at unit level because they involve other blocks:

1. **Stale writeback after a squash.** Writeback is not gated by squash in
   WritebackCommitUnitL5. A killed `div` or a load waiting on memory that writes
   back after the flush would hit a reallocated register. The scoreboard's
   "writeback of P.. belongs to no in-flight instruction" check catches it once
   fed from the full core. Directed: flush with a long `div` / delayed load in
   flight, then reuse registers right away.
2. **ROB carrying preg / ppreg to commit.** The commit-order check catches a ROB that
   returns the wrong pair.
3. **Squash at commit vs decode.** `should_squash` must block the rename in the
   flush cycle. Covered by `cg_flush.cp_blocked` from the full core.
4. **Jumps that write rd** (`jal` / `jalr`) committing in the flush cycle, and
   **traps** (ecall: no free, no architectural update).
5. **Data correctness:** committed results match the ISS, and
   `PRF[art[rd]] == ISS value` at each commit. This needs the register file and
   the trace, which only the full core has.
6. **Back-pressure interplay:** an empty free list together with a full ROB,
   store-queue-full stalls and sequence-number wrap.
