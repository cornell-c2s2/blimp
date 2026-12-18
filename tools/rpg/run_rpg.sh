#!/usr/bin/env bash
#=========================================================================
# run_rpg.sh: generate programs and run each on BlimpV10 vs the ISS
#=========================================================================
# Usage:
#   tools/rpg/run_rpg.sh <first_seed> <count> [generator options...]
# Example:
#   tools/rpg/run_rpg.sh 1 50 --length 300 --pool 4 --sram-pct 20
#
# Needs the BlimpV10_rpg_test binary, built with VCS:
#   cmake -S . -B build -DCMAKE_Verilog_COMPILER_ID=VCS -DBLIMP_LINT=OFF
#   make -C build BlimpV10_rpg_test
# Override its location with RPG_SIM=<path>. Programs, logs and commit
# traces go to RPG_OUT (default rpg_out/). Each program runs on both test
# suites (1: defaults, 2: 33 physical registers and slower memory).
# Exits non-zero if any run failed.

set -u
BLIMP_ROOT=$(git -C "$(dirname "$0")" rev-parse --show-toplevel)
SIM=${RPG_SIM:-$BLIMP_ROOT/build/BlimpV10_rpg_test}
OUT=${RPG_OUT:-rpg_out}
FIRST=$1; COUNT=$2; shift 2
mkdir -p "$OUT"

pass=0; fail=0
for (( seed=FIRST; seed<FIRST+COUNT; seed++ )); do
  prog=$OUT/prog_s$seed.txt
  python3 "$BLIMP_ROOT/tools/rpg/blimp_rpg.py" --seed "$seed" "$@" --out "$prog" || exit 2
  for suite in 1 2; do
    log=$OUT/run_s${seed}_suite$suite.log
    "$SIM" +test-suite=$suite +prog="$prog" +trace_out="$OUT/trace_s${seed}_suite$suite.txt" \
      > "$log" 2>&1
    if grep -q "retirements matched the ISS" "$log"; then
      pass=$((pass+1))
    else
      fail=$((fail+1))
      echo "FAIL seed=$seed suite=$suite ($log)"
      grep -A3 "FIRST MISMATCH" "$log" | sed 's/^/    /'
      grep -m3 -E "rename_sb|rename check FAILED" "$log" | sed 's/^/    /'
      grep -m1 -E "Fatal|timeout" "$log" | sed 's/^/    /'
    fi
  done
done
echo "runs passed $pass, failed $fail"
[ $fail -eq 0 ]
