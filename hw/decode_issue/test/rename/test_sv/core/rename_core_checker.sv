//========================================================================
// rename_core_checker.sv
//========================================================================
// Runs the rename testbench's monitor, scoreboard and coverage against a
// RenameTable inside a full core, while the core runs a real program.
// The classes are the unit testbench's, unchanged: they only consume
// rename_mon_txn objects built from a rename_if, so all that changes
// between the unit bench and a full core is who drives the rename_if.
//
// The enclosing test drives rif from the core's hierarchy (see
// BlimpV10_rpg_test.v for BlimpV10) and calls:
//
//   start()    after the core comes out of reset: resets the model
//   finish()   at the end of the program: drains the mailboxes, prints
//              the statistics and coverage, returns the error count
//
// While rif.rst is high (core in reset, or checking not started) the
// monitor publishes nothing.
//
// There is no end-of-test "nothing in flight" check: a program ends in a
// jump-to-self loop with instructions still in flight.

`ifndef RENAME_CORE_CHECKER_SV
`define RENAME_CORE_CHECKER_SV

`include "hw/decode_issue/test/rename/test_sv/package/rename_pkg.sv"
`include "hw/decode_issue/test/rename/test_sv/rename_if.sv"

module rename_core_checker #(
  parameter int NUM_PREGS = 36
) (
  rename_if rif
);
  import rename_pkg::*;

  initial begin
    if( ( NUM_PREGS < 33 ) || ( NUM_PREGS > 64 ) )
      $fatal( 1, "rename_core_checker: NUM_PREGS must be 33..64, got %0d", NUM_PREGS );
  end

  mailbox #(rename_mon_txn) mon2sb;
  mailbox #(rename_mon_txn) mon2cov;
  rename_monitor    mon;
  rename_scoreboard sb;
  rename_coverage   cov;

  initial begin
    mon2sb  = new();
    mon2cov = new();
    mon     = new( rif, mon2sb, mon2cov );
    sb      = new( mon2sb, NUM_PREGS );
    cov     = new( mon2cov, NUM_PREGS );
    fork
      mon.run();
      sb.run();
      cov.run();
    join_none
  end

  // Call while rif.rst is still high, right after the core's reset.
  function void start();
    sb.reset();
    cov.reset();
    mon.cycle = 0;
  endfunction

  task automatic finish( input string label, output int unsigned errors );
    repeat( 2 ) @( posedge rif.clk );
    wait( ( mon2sb.num() == 0 ) && ( mon2cov.num() == 0 ) );
    #1;
    $display( "" );
    $display( "  rename check (%s, %0d physical registers):", label, NUM_PREGS );
    $display( "  cycles %0d  renames %0d (+%0d without a destination)  stalls %0d  completes %0d  commits %0d  frees %0d  flushes %0d  max in flight %0d",
              sb.n_cycles, sb.n_renames, sb.n_x0_renames, sb.n_stalls, sb.n_completes,
              sb.n_commits, sb.n_frees, sb.n_flushes, sb.max_inflight );
    cov.report();
    $display( "  checks %0d  errors %0d", sb.check_count, sb.error_count );
    errors = sb.error_count;
  endtask

endmodule

`endif // RENAME_CORE_CHECKER_SV
