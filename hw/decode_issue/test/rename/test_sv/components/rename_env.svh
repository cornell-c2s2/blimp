//========================================================================
// rename_env.svh
//========================================================================
// Builds and connects the components. The env is the same for every
// test; tests only change the generator stream and the knobs.
//
//   generator --gen2drv--> driver ==> DUT ==> monitor --mon2sb--> scoreboard (+ model)
//                                                    \--mon2cov-> coverage
//
// End condition: the generator has sent all items, the driver reports
// that every instruction committed or was flushed and nothing is in
// flight, and the scoreboard and coverage have drained their mailboxes.
// Then the scoreboard confirms its model has nothing in flight either.

class rename_env;

  virtual rename_if         vif;
  int unsigned              num_pregs;

  mailbox #(rename_item)    gen2drv;
  mailbox #(rename_mon_txn) mon2sb;
  mailbox #(rename_mon_txn) mon2cov;

  rename_generator  gen;
  rename_driver     drv;
  rename_monitor    mon;
  rename_scoreboard sb;
  rename_coverage   cov;

  int unsigned timeout_cycles = 200000;

  function new( virtual rename_if vif, int unsigned num_pregs );
    this.vif       = vif;
    this.num_pregs = num_pregs;
    gen2drv = new();
    mon2sb  = new();
    mon2cov = new();
    gen = new( gen2drv );
    drv = new( vif, gen2drv );
    mon = new( vif, mon2sb, mon2cov );
    sb  = new( mon2sb, num_pregs );
    cov = new( mon2cov, num_pregs );
  endfunction

  function void reset();
    sb.reset();
    cov.reset();
  endfunction

  task run();
    fork
      gen.run();
      drv.run();
      mon.run();
      sb.run();
      cov.run();
    join_none
  endtask

  // Returns 1 if the test ended normally, 0 on timeout.
  task wait_for_end( output bit ok );
    int unsigned cycles = 0;
    ok = 0;
    wait( gen.done );
    while( !drv.idle_now() ) begin
      @( posedge vif.clk );
      if( ++cycles > timeout_cycles ) begin
        sb.fail( -1, $sformatf( "timeout after %0d cycles: %0d instructions still in flight, %0d queued",
                                timeout_cycles, drv.rob.size(), gen2drv.num() ) );
        return;
      end
    end
    // Let the last cycle reach the scoreboard and coverage.
    repeat( 2 ) @( posedge vif.clk );
    wait( ( mon2sb.num() == 0 ) && ( mon2cov.num() == 0 ) );
    #1;
    ok = 1;
  endtask

  // End-of-test checks that compare stimulus bookkeeping with what the
  // scoreboard observed: nothing lost, nothing duplicated.
  function void end_checks();
    sb.final_check();
    sb.check( drv.instrs_fetched == gen.num_instrs, -1,
      $sformatf( "driver fetched %0d instructions, generator made %0d",
                 drv.instrs_fetched, gen.num_instrs ) );
    sb.check( drv.retired() == gen.num_instrs, -1,
      $sformatf( "%0d instructions committed or flushed, expected %0d",
                 drv.retired(), gen.num_instrs ) );
    sb.check( drv.renamed == sb.n_renames + sb.n_x0_renames, -1,
      $sformatf( "driver saw %0d renames accepted, monitor saw %0d",
                 drv.renamed, sb.n_renames + sb.n_x0_renames ) );
    sb.check( drv.stall_cycles == sb.n_stalls, -1,
      $sformatf( "driver saw %0d stall cycles, monitor saw %0d",
                 drv.stall_cycles, sb.n_stalls ) );
  endfunction

  function void report( string test_name, int unsigned seed );
    $display( "" );
    $display( "  test %s  seed %0d  physical registers %0d", test_name, seed, num_pregs );
    $display( "  cycles %0d  renames %0d (+%0d x0)  stalls %0d (+%0d blocked by flush)  commits %0d  frees %0d  flushes %0d  max in flight %0d",
              sb.n_cycles, sb.n_renames, sb.n_x0_renames, sb.n_stalls, sb.n_flush_blocked, sb.n_commits,
              sb.n_frees, sb.n_flushes, sb.max_inflight );
    $display( "  instructions %0d: committed %0d, flushed %0d", gen.num_instrs,
              drv.committed, drv.flushed );
    cov.report();
    $display( "  checks %0d  errors %0d", sb.check_count, sb.error_count );
    if( sb.error_count == 0 ) $display( "  [ PASSED ] %s", test_name );
    else                      $display( "  [ FAILED ] %s", test_name );
  endfunction

endclass
