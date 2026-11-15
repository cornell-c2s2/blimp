#!/usr/bin/env bash
#=========================================================================
# mutation_check.sh: does the rename testbench catch real bugs?
#=========================================================================
# Copies RenameTable.v, injects one known bug at a time, rebuilds the
# bench against the mutant and runs every test (N=36, seed 1, short
# random streams). A mutant counts as "killed" if any test fails or
# times out. Every mutant here corresponds to a bug that a test comment
# says it catches; a surviving mutant means a check is missing.
#
# The RTL in the repository is never modified. Work happens in
# test_sv/mutants/ (git-ignored).
#
# Usage: ./mutation_check.sh            (from test_sv/, VCS on PATH or VCS_HOME set)

set -u
cd "$(dirname "$0")"
TEST_SV=$PWD
BLIMP_ROOT=$(git rev-parse --show-toplevel)
export BLIMP_ROOT
VCS_HOME=${VCS_HOME:-/opt/synopsys/vcs/V-2023.12-SP2-1}
export VCS_HOME
VCS=$(command -v vcs || echo "$VCS_HOME/bin/vcs")

TESTS=${TESTS:-"test_back_to_back_same_dest test_raw_multi_writer test_x0 test_free_list_empty
       test_flush_recovery test_random_reuse test_random_flush test_all_registers"}
ONLY=${ONLY:-}

WORK=$TEST_SV/mutants
rm -rf "$WORK"; mkdir -p "$WORK"

# name | python expression applied to the RTL text (s)
MUTANTS=(
  "commit_frees_new_reg|s.replace('assign free_ppreg = commit.ppreg;', 'assign free_ppreg = commit.preg;')"
  "x0_needs_free_reg|s.replace('assign alloc_rdy = !recovering & ((alloc_areg == 0) | (|preg_alloc_sel_in));', 'assign alloc_rdy = !recovering & (|preg_alloc_sel_in);')"
  "no_stall_when_empty|s.replace('assign alloc_rdy = !recovering & ((alloc_areg == 0) | (|preg_alloc_sel_in));', 'assign alloc_rdy = !recovering;')"
  "no_writeback_bypass|s.replace('lookup_pending[0] = 1\\'b0; // Bypass', 'lookup_pending[0] = rename_table[lookup_areg[0]].pending;')"
  "complete_never_clears_pending|s.replace('rename_table_next[i].pending = 1\\'b0;', 'rename_table_next[i].pending = rename_table[i].pending;', 1)"
  "recover_keeps_pending|s.replace(\"'{pending: 1'b0, preg: recovery_map[i]}\", \"'{pending: rename_table[i].pending, preg: recovery_map[i]}\")"
  "recover_ignores_same_cycle_commit|s.replace(\"'{pending: 1'b0, preg: recovery_map[i]}\", \"'{pending: 1'b0, preg: art.architectural_rename_table[i]}\")"
  "recover_keeps_free_list|s.replace('        if( recovering ) begin\n          free_list_next[i] = 1\\'b1;', '        if( 1\\'b0 ) begin\n          free_list_next[i] = 1\\'b1;')"
  "lookup_uses_committed_map|s.replace('lookup_preg[0]    = rename_table[lookup_areg[0]].preg;', 'lookup_preg[0]    = art.architectural_rename_table[lookup_areg[0]];')"
  "x20_entry_never_updates|s.replace('if( alloc_xfer & ( alloc_areg == i )) begin', 'if( alloc_xfer & ( alloc_areg == i ) & ( i != 20 )) begin')"
  "commit_never_frees|s.replace('assign free_val   = commit.val &', 'assign free_val   = 1\\'b0 & commit.val &')"
)

killed=0; survived=0
for m in "${MUTANTS[@]}"; do
  name=${m%%|*}; expr=${m#*|}
  if [ -n "$ONLY" ] && [ "$ONLY" != "$name" ]; then continue; fi
  dir=$WORK/$name; mkdir -p "$dir"
  python3 - "$BLIMP_ROOT/hw/decode_issue/RenameTable.v" "$dir/RenameTable.v" "$expr" <<'EOF'
import sys
src, dst, expr = sys.argv[1], sys.argv[2], sys.argv[3]
s = open(src).read()
t = eval(expr)
if t == s:
    sys.exit("mutation did not apply: " + expr)
open(dst, 'w').write(t)
EOF
  if [ $? -ne 0 ]; then echo "ERROR  $name: mutation did not apply"; exit 2; fi

  sed "s#\$BLIMP_ROOT/hw/decode_issue/RenameTable.v#$dir/RenameTable.v#" \
      "$TEST_SV/modules.f" > "$dir/modules.f"
  ( cd "$dir" && "$VCS" -sverilog -full64 -timescale=1ns/1ps \
      +incdir+"$BLIMP_ROOT" +incdir+"$TEST_SV" -f modules.f -top rename_test \
      -o simv -l compile.log >/dev/null 2>&1 ) || { echo "ERROR  $name: compile failed ($dir/compile.log)"; exit 2; }

  failed=""
  for t in $TESTS; do
    ( cd "$dir" && ./simv +TEST=$t +seed=1 +items=500 +timeout=5000 > "run_$t.log" 2>&1 )
    grep -q "\[ PASSED \]" "$dir/run_$t.log" || failed="$failed $t"
  done
  if [ -n "$failed" ]; then
    echo "KILLED    $name  (failed:$failed)"; killed=$((killed+1))
  else
    echo "SURVIVED  $name  (no test failed: a check is missing)"; survived=$((survived+1))
  fi
done

echo "mutants killed $killed, survived $survived"
[ $survived -eq 0 ]
