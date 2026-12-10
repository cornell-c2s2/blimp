//========================================================================
// PerfCounters_test.v
//========================================================================
// A testbench for the performance counters

`include "test/TestUtils.v"
`include "hw/csr/PerfCounters.v"
`include "intf/CSRIntf.v"

import TestEnv::*;
import PerfDefs::*;

//========================================================================
// PerfCountersTestSuite
//========================================================================

module PerfCountersTestSuite #(
  parameter p_suite_num = 0
);

  string suite_name = $sformatf("%0d: PerfCountersTestSuite", p_suite_num);

  //----------------------------------------------------------------------
  // Setup
  //----------------------------------------------------------------------

  logic clk, rst;

  TestUtils t( .* );

  //----------------------------------------------------------------------
  // Instantiate design under test
  //----------------------------------------------------------------------

  perf_slot_t slot;
  logic       commit;
  logic       complete;
  logic       branch_squash;
  logic       trap_squash;
  logic       load_req;
  logic       load_resp;

  CSRIntf csr();

  PerfCounters dut (
    .csr (csr),
    .*
  );

  task idle();
    slot          = SLOT_FETCH;
    commit        = 1'b0;
    complete      = 1'b0;
    branch_squash = 1'b0;
    trap_squash   = 1'b0;
    load_req      = 1'b0;
    load_resp     = 1'b0;
  endtask

  initial idle();

  //----------------------------------------------------------------------
  // Helpers
  //----------------------------------------------------------------------
  // Inputs are driven #1 after the rising edge and count at the next
  // edge. check_read waits #1 for the combinational read, so at most
  // eight reads fit between two edges

  initial csr.addr = '0;

  task step( int n = 1 );
    repeat( n ) #10;
  endtask

  function automatic logic [31:0] counter( int idx );
    return dut.count[idx][31:0];
  endfunction

  task check_read( input logic [11:0] addr, input logic [31:0] exp );
    csr.addr = addr;
    #1;
    `CHECK_EQ( csr.rdata, exp );
  endtask

  //----------------------------------------------------------------------
  // test_case_1_cycle
  //----------------------------------------------------------------------

  task test_case_1_cycle();
    t.test_case_begin( "test_case_1_cycle" );
    if( !t.run_test ) return;

    `CHECK_EQ( counter( PERF_CYCLE ), 32'd0 );
    step( 5 );
    `CHECK_EQ( counter( PERF_CYCLE ),   32'd5 );
    `CHECK_EQ( counter( PERF_INSTRET ), 32'd0 );
    check_read( 12'hB00, 32'd5 ); // mcycle
    check_read( 12'hC00, 32'd5 ); // cycle
    check_read( 12'hB80, 32'd0 ); // mcycleh

    t.test_case_end();
  endtask

  //----------------------------------------------------------------------
  // test_case_2_slots
  //----------------------------------------------------------------------
  // Slot s is held for s + 1 cycles; every cycle counts in exactly one
  // slot

  task test_case_2_slots();
    t.test_case_begin( "test_case_2_slots" );
    if( !t.run_test ) return;

    for( int s = 0; s < 8; s++ ) begin
      slot = perf_slot_t'(s);
      step( s + 1 );
    end
    idle();

    for( int s = 0; s < 8; s++ )
      `CHECK_EQ( counter( PERF_SLOT_BASE + s ), 32'(s + 1) );
    `CHECK_EQ( counter( PERF_CYCLE ), 32'd36 );

    t.test_case_end();
  endtask

  //----------------------------------------------------------------------
  // test_case_3_events
  //----------------------------------------------------------------------

  task test_case_3_events();
    t.test_case_begin( "test_case_3_events" );
    if( !t.run_test ) return;

    slot     = SLOT_ISSUE;
    commit   = 1'b1;
    complete = 1'b1;
    step( 2 );
    complete      = 1'b0;
    branch_squash = 1'b1;
    step( 1 );
    commit        = 1'b0;
    branch_squash = 1'b0;
    trap_squash   = 1'b1;
    step( 1 );
    idle();

    `CHECK_EQ( counter( PERF_INSTRET ),       32'd3 );
    `CHECK_EQ( counter( PERF_COMPLETE ),      32'd2 );
    `CHECK_EQ( counter( PERF_BRANCH_SQUASH ), 32'd1 );
    `CHECK_EQ( counter( PERF_TRAP_SQUASH ),   32'd1 );
    check_read( 12'hC02, 32'd3 ); // instret

    t.test_case_end();
  endtask

  //----------------------------------------------------------------------
  // test_case_4_loads
  //----------------------------------------------------------------------
  // Two overlapping loads, accepted at cycles 0 and 1 and answered at
  // cycles 3 and 4. Decode is stalled on an operand throughout, and a
  // result completes at cycle 2

  task test_case_4_loads();
    t.test_case_begin( "test_case_4_loads" );
    if( !t.run_test ) return;

    slot = SLOT_OPERAND;

    load_req  = 1'b1; step( 2 ); // cycles 0-1: outstanding 0, 1
    load_req  = 1'b0;
    complete  = 1'b1; step( 1 ); // cycle 2:    outstanding 2
    complete  = 1'b0;
    load_resp = 1'b1; step( 2 ); // cycles 3-4: outstanding 2, 1
    idle();                      // cycle 5:    outstanding 0
    step( 1 );

    `CHECK_EQ( counter( PERF_LOAD_REQ ),  32'd2 );
    `CHECK_EQ( counter( PERF_LOAD_WAIT ), 32'd6 ); // 0 + 1 + 2 + 2 + 1
    `CHECK_EQ( counter( PERF_MEM_STALL ), 32'd3 ); // cycles 1, 3 and 4

    t.test_case_end();
  endtask

  //----------------------------------------------------------------------
  // test_case_5_addresses
  //----------------------------------------------------------------------

  task test_case_5_addresses();
    t.test_case_begin( "test_case_5_addresses" );
    if( !t.run_test ) return;

    step( 3 );

    check_read( 12'hB01, 32'd0 ); // time is not implemented
    check_read( 12'hB00 + 12'(PERF_NUM_COUNTERS), 32'd0 );
    check_read( 12'hB1F, 32'd0 );

    `CHECK_EQ( is_counter_csr( 12'hB00 ), 1'b1 );
    `CHECK_EQ( is_counter_csr( 12'hB9F ), 1'b1 );
    `CHECK_EQ( is_counter_csr( 12'hC83 ), 1'b1 );
    `CHECK_EQ( is_counter_csr( 12'hB20 ), 1'b0 );
    `CHECK_EQ( is_counter_csr( 12'hBA0 ), 1'b0 );
    `CHECK_EQ( is_counter_csr( 12'h300 ), 1'b0 );

    t.test_case_end();
  endtask

  //----------------------------------------------------------------------
  // run_test_suite
  //----------------------------------------------------------------------

  task run_test_suite();
    t.test_suite_begin( suite_name );

    test_case_1_cycle();
    test_case_2_slots();
    test_case_3_events();
    test_case_4_loads();
    test_case_5_addresses();

  endtask
endmodule

//========================================================================
// PerfCounters_test
//========================================================================

module PerfCounters_test;
  PerfCountersTestSuite #(1) suite_1();

  int s;

  initial begin
    test_bench_begin( `__FILE__ );
    s = get_test_suite();

    if ((s <= 0) || (s == 1)) suite_1.run_test_suite();

    test_bench_end();
  end
endmodule
