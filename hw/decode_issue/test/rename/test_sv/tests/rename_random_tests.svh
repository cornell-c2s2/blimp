//========================================================================
// rename_random_tests.svh
//========================================================================
// Constrained-random tests. Knobs can be overridden on the command line:
//   +items=<n>   instructions (default 2000)
//   +pool=<n>    destinations and sources drawn from x1..x<n> (default 4)
//   +stall=<pct> chance a ready head is held back one cycle (default 30)
//
// The scoreboard checks every cycle; these tests only shape the traffic.

function automatic int unsigned plusarg_int( string name, int unsigned dflt );
  int unsigned v;
  if( $value$plusargs( { name, "=%d" }, v ) ) return v;
  return dflt;
endfunction

//------------------------------------------------------------------------
// test_random_reuse
//------------------------------------------------------------------------
// What: a long random stream where every instruction reads and writes one
//   of only four registers (x1..x4, plus some x0), with random writeback
//   latencies and random commit backpressure. No flushes.
// Why: heavy reuse means each register usually has several writers in
//   flight, readers almost always depend on a pending writer, and the free
//   list repeatedly runs dry and refills. That is where allocation,
//   lookup and free bugs show up.
// Bug it catches: e.g. commit freeing the new register (commit.preg)
//   instead of the old one (commit.ppreg). x3 would then point at a free
//   register, the next rename would hand that register to another
//   instruction, and two live values would share one register. The
//   scoreboard reports "P.. is free but the rename table maps x3 to it"
//   the cycle after the bad commit.
// Expected: zero errors; every instruction commits; all spare registers
//   are free again at the end.

class test_random_reuse extends rename_base_test;
  function new( rename_env env, int unsigned seed );
    super.new( env, seed );
    name = "test_random_reuse";
  endfunction

  virtual function void configure();
    env.gen.pool_size        = plusarg_int( "pool", 4 );
    env.gen.x0_pct           = 5;
    env.gen.max_delay        = 8;
    env.drv.commit_stall_pct = plusarg_int( "stall", 30 );
  endfunction

  virtual function void build_stimulus();
    env.gen.add_random( plusarg_int( "items", 2000 ) );
  endfunction

  // The point of the test is pressure, so confirm it happened.
  virtual function void check_scenario();
    expect_true( env.sb.n_stalls > 0, "free list never ran out (no stalls)" );
    expect_true( env.sb.n_renames > 0, "nothing was renamed" );
  endfunction
endclass

//------------------------------------------------------------------------
// test_random_flush
//------------------------------------------------------------------------
// What: the same register-reuse stream, plus taken branches, jumps that
//   write a link register, and ecalls at random points. Each of these
//   flushes all younger instructions when it commits.
// Why: flushes discard a random number of in-flight writers, sometimes
//   while the free list is empty, sometimes in the same cycle as a
//   writeback or a rename attempt. Recovery must restore the rename table
//   from the ArchitecturalRenameTable and return every discarded register.
// Bug it catches: e.g. the ArchitecturalRenameTable not including the
//   commit that happens in the flush cycle. For a `jal x1` that flushes,
//   x1 would be restored to its old register, the jump's own register
//   would never be freed (leak), and the scoreboard reports "after flush:
//   rename table x1 -> .." and a conservation (leaked register) error.
// Expected: zero errors; flushes of both causes with 0, 1 and many younger
//   writers (see the flush coverage).

class test_random_flush extends rename_base_test;
  function new( rename_env env, int unsigned seed );
    super.new( env, seed );
    name = "test_random_flush";
  endfunction

  virtual function void configure();
    env.gen.pool_size        = plusarg_int( "pool", 4 );
    env.gen.x0_pct           = 5;
    env.gen.max_delay        = 8;
    env.gen.branch_pct       = 4;
    env.gen.jal_pct          = 2;
    env.gen.ecall_pct        = 2;
    env.drv.commit_stall_pct = plusarg_int( "stall", 30 );
  endfunction

  virtual function void build_stimulus();
    env.gen.add_random( plusarg_int( "items", 2000 ) );
  endfunction

  virtual function void check_scenario();
    int unsigned branch = 0, ecall = 0, many = 0;
    foreach( env.sb.log[i] ) begin
      if( env.sb.log[i].kind != MON_FLUSH ) continue;
      if( env.sb.log[i].cause == CAUSE_BRANCH ) branch++;
      if( env.sb.log[i].cause == CAUSE_ECALL )  ecall++;
      if( env.sb.log[i].younger >= 2 )          many++;
    end
    expect_true( branch > 0, "no branch flush happened" );
    expect_true( ecall  > 0, "no ecall flush happened" );
    // With one spare register (NUM_PREGS = 33) at most one writer can be
    // in flight, so a flush can never discard two.
    if( env.num_pregs - 32 >= 2 )
      expect_true( many > 0, "no flush discarded two or more writers" );
  endfunction
endclass
