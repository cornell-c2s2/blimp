# rpg: random programs for full BLIMP

Generates constrained-random RV32IM programs, runs each on BlimpV10 and the ISS in
lockstep, and reports the first retirement that differs. See `DESIGN.md` for the
survey, design decisions and coverage plan.

```sh
# Build once (default Verilator flow; BlimpV10 does not compile under VCS yet)
cmake -S . -B build-vl && make -C build-vl BlimpV10_rpg_test

# One program
tools/rpg/blimp_rpg.py --seed 7 --length 300 --pool 4 --out /tmp/p.txt
build-vl/BlimpV10_rpg_test +test-suite=1 +prog=/tmp/p.txt +trace_out=/tmp/t.txt

# A batch (both suites per program), then coverage
RPG_OUT=rpg_out tools/rpg/run_rpg.sh 1 40 --length 300 --pool 4 --sram-pct 20 --loop-pct 10
tools/rpg/rpg_coverage.py rpg_out

# Self-test: must report a wdata mismatch at retirement 2
build-vl/BlimpV10_rpg_test +test-suite=1 +prog=tools/rpg/selftest_mismatch.txt
```

Knobs (`blimp_rpg.py --help`):

| Knob | Controls |
|---|---|
| `--seed` | reproducible program |
| `--length` | number of random instructions in the body |
| `--pool` | how many of x1..x27 are used (small = heavy rename reuse) |
| `--x0-pct` | how often x0 is used |
| `--weight CAT=N` | category weights: alu alui upper mul div load store branch jump csr ecall |
| `--max-skip` | how far forward a branch may jump |
| `--loop-pct`, `--loop-iters` | bounded loops |
| `--sram-pct` | share of memory ops in the 0x8000_0000 SRAM window |

Test plusargs:

| Plusarg | Effect |
|---|---|
| `+prog=` | program to run |
| `+trace_out=` | write the commit trace (used by `rpg_coverage.py`) |
| `+max_cycles=` | timeout |
| `+full_arch` | compare trap, redirect and CSR fields; needs V10 to drive the arch trace payload |
