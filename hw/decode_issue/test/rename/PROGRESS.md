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
| 4. Random tests, suites, Makefile flow, coverage report | todo |
| 5. README with test explanations and full-core notes | todo |
| Phase 2: random program generator exploration | not started |

## Open questions

- None yet.

## Next step

Mutation check: inject known bugs into a copy of RenameTable.v and confirm the bench catches each one; then coverage report and seed reproducibility check.
