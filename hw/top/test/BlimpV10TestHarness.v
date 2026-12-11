//========================================================================
// BlimpV10TestHarness.v
//========================================================================
// A top-level testing harness for Blimp V10 (late commit, store queue,
// completed store buffer). Same API as BlimpV9_csrTestHarness: asm(),
// data(), check_trace(), check_traces(). The difference is the memory:
// V10 has three ports (instruction fetch, loads, committed stores), all
// served by one MemIntfTestServer_NPort so they share one memory image.

`ifndef HW_TOP_TEST_BLIMPV10TESTHARNESS_V
`define HW_TOP_TEST_BLIMPV10TESTHARNESS_V

`include "asm/assemble.v"
`include "hw/top/BlimpV10.v"
`include "intf/MemIntf.v"
`include "intf/InstTraceNotif.v"
`include "test/fl/MemIntfTestServer_NPort.v"
`include "test/fl/ArchTraceSub.v"
`include "fl/fl_vtrace.v"

import TestEnv::*;

module BlimpV10TestHarness #(
  parameter p_opaq_bits     = 8,
  parameter p_seq_num_bits  = 5,
  parameter p_num_phys_regs = 36,

  parameter p_mem_send_intv_delay = 1,
  parameter p_mem_recv_intv_delay = 1,

  parameter p_check_fl = 0
);

  //----------------------------------------------------------------------
  // Setup
  //----------------------------------------------------------------------

  logic clk, rst;
  TestUtils t( .* );

  initial t.timeout = 80000;

  `MEM_REQ_DEFINE ( p_opaq_bits );
  `MEM_RESP_DEFINE( p_opaq_bits );

  //----------------------------------------------------------------------
  // Instantiate design under test
  //----------------------------------------------------------------------

  MemIntf #(
    .p_opaq_bits (p_opaq_bits)
  ) mem_intf[3]();

  InstTraceNotif inst_trace_notif();

  logic inst_trace_deq_rdy = 1'b0;
  logic debug               = 1'b0;
  logic mtip                = 1'b0;   // no timer/software interrupts in rpg
  logic msip                = 1'b0;

  BlimpV10 #(
    .p_opaq_bits     (p_opaq_bits),
    .p_seq_num_bits  (p_seq_num_bits),
    .p_num_phys_regs (p_num_phys_regs)
  ) dut (
    .inst_mem           (mem_intf[0]),
    .data_mem           (mem_intf[1]),
    .store_mem          (mem_intf[2]),
    .inst_trace         (inst_trace_notif),
    .inst_trace_deq_rdy (inst_trace_deq_rdy),
    .debug              (debug),
    .*
  );

  //----------------------------------------------------------------------
  // FL Memory (one image behind all three ports)
  //----------------------------------------------------------------------

  MemIntfTestServer_NPort #(
    .t_req_msg         (`MEM_REQ ( p_opaq_bits )),
    .t_resp_msg        (`MEM_RESP( p_opaq_bits )),
    .p_num_ports       (3),
    .p_send_intv_delay (p_mem_send_intv_delay),
    .p_recv_intv_delay (p_mem_recv_intv_delay),
    .p_opaq_bits       (p_opaq_bits)
  ) fl_mem (
    .dut (mem_intf),
    .*
  );

  logic [31:0] asm_binary;

  // Load one instruction into both the RTL memory and the ISS.
  task asm(
    input logic [31:0] addr,
    input string       inst
  );
    asm_binary = assemble( inst, addr );
    fl_mem.init_mem( addr, asm_binary );
    fl_init        ( addr, asm_binary );
  endtask

  // Load one data word into both the RTL memory and the ISS.
  task data(
    input logic [31:0] addr,
    input logic [31:0] data
  );
    fl_mem.init_mem( addr, data );
    fl_init        ( addr, data );
  endtask

  //----------------------------------------------------------------------
  // Instruction Tracing
  //----------------------------------------------------------------------

  ArchTraceSub inst_trace_sub (
    .arch  (inst_trace_notif.arch),
    .val   (inst_trace_notif.val),
    .*
  );

  // Directed check of one retirement. With p_check_fl the expectation is
  // also compared against the ISS.
  task check_trace(
    input logic [31:0] pc,
    input logic  [4:0] waddr,
    input logic [31:0] wdata,
    input logic        wen
  );
    logic        success;
    arch_trace_t golden_trace;

    if( p_check_fl ) begin
      success = fl_arch_trace( golden_trace );
      if( !success )
        $fatal( 1, "ISS did not produce the expected retirement at %h", pc );

      `CHECK_EQ( golden_trace.pc,  pc  );
      `CHECK_EQ( golden_trace.gen_regs_wen, wen );
      if( wen ) begin
        `CHECK_EQ( golden_trace.gen_regs_waddr, waddr );
        `CHECK_EQ( golden_trace.gen_regs_wdata, wdata );
      end

      inst_trace_sub.check_arch_trace( golden_trace );
      return;
    end

    inst_trace_sub.check_legacy( pc, waddr, wdata, wen );
  endtask

  // Compare every retirement against the ISS until the ISS stops.
  logic        check_traces_success;
  arch_trace_t check_traces_fl_trace;

  task check_traces();
    while( 1 ) begin
      check_traces_success = fl_arch_trace( check_traces_fl_trace );
      if( !check_traces_success ) return;
      inst_trace_sub.check_arch_trace( check_traces_fl_trace );
    end
  endtask

  //----------------------------------------------------------------------
  // Linetracing
  //----------------------------------------------------------------------

  string trace;

  // verilator lint_off BLKSEQ
  always @( posedge clk ) begin
    #2;
    trace = "";

    trace = {trace, fl_mem.trace( t.trace_level )};
    trace = {trace, " || "};
    trace = {trace, dut.trace( t.trace_level )};
    trace = {trace, " || "};
    trace = {trace, inst_trace_sub.trace( t.trace_level )};

    t.trace( trace );
  end
  // verilator lint_on BLKSEQ
endmodule

`endif // HW_TOP_TEST_BLIMPV10TESTHARNESS_V
