//========================================================================
// PerfCounters.v
//========================================================================
// Performance counters for top-down analysis, read through CSRFile.
// Counters are read-only; software measures a region by subtracting two
// reads. Average load latency is LOAD_WAIT / LOAD_REQ

`ifndef HW_CSR_PERFCOUNTERS_V
`define HW_CSR_PERFCOUNTERS_V

`include "defs/PerfDefs.v"
`include "intf/CSRIntf.v"

import PerfDefs::*;

module PerfCounters #(
  parameter p_counter_bits = 64
) (
  input  logic       clk,
  input  logic       rst,

  //----------------------------------------------------------------------
  // Events
  //----------------------------------------------------------------------

  input  perf_slot_t slot,
  input  logic       commit,
  input  logic       complete,
  input  logic       branch_squash,
  input  logic       trap_squash,
  input  logic       load_req,  // Data memory request accepted
  input  logic       load_resp, // Data memory response accepted

  //----------------------------------------------------------------------
  // Read port
  //----------------------------------------------------------------------

  CSRIntf.F_intf     csr
);

  //----------------------------------------------------------------------
  // Loads outstanding
  //----------------------------------------------------------------------

  logic [7:0] loads_outstanding;

  always_ff @( posedge clk ) begin
    if( rst )
      loads_outstanding <= '0;
    else
      loads_outstanding <= loads_outstanding + 8'(load_req) - 8'(load_resp);
  end

  //----------------------------------------------------------------------
  // Increments
  //----------------------------------------------------------------------

  logic backend_stall;
  assign backend_stall = ( slot == SLOT_SERIAL  ) | ( slot == SLOT_OPERAND ) |
                         ( slot == SLOT_PREG    ) | ( slot == SLOT_SQ      ) |
                         ( slot == SLOT_PIPE    );

  logic mem_stall;
  assign mem_stall = backend_stall & !complete & ( loads_outstanding != 0 );

  logic [7:0] inc [PERF_NUM_COUNTERS];

  always_comb begin
    for( int i = 0; i < PERF_NUM_COUNTERS; i++ )
      inc[i] = '0;

    inc[PERF_CYCLE]                  = 8'd1;
    inc[PERF_INSTRET]                = 8'(commit);
    inc[PERF_SLOT_BASE + int'(slot)] = 8'd1;
    inc[PERF_BRANCH_SQUASH]          = 8'(branch_squash);
    inc[PERF_TRAP_SQUASH]            = 8'(trap_squash);
    inc[PERF_COMPLETE]               = 8'(complete);
    inc[PERF_MEM_STALL]              = 8'(mem_stall);
    inc[PERF_LOAD_REQ]               = 8'(load_req);
    inc[PERF_LOAD_WAIT]              = loads_outstanding;
  end

  //----------------------------------------------------------------------
  // Counters
  //----------------------------------------------------------------------

  logic [p_counter_bits-1:0] count [PERF_NUM_COUNTERS];

  always_ff @( posedge clk ) begin
    for( int i = 0; i < PERF_NUM_COUNTERS; i++ ) begin
      if( rst )
        count[i] <= '0;
      else
        count[i] <= count[i] + p_counter_bits'(inc[i]);
    end
  end

  //----------------------------------------------------------------------
  // Read
  //----------------------------------------------------------------------

  logic  [4:0] read_idx;
  logic [63:0] read_val;

  assign read_idx = counter_idx( csr.addr );

  always_comb begin
    if( int'(read_idx) < PERF_NUM_COUNTERS )
      read_val = 64'(count[read_idx]);
    else
      read_val = '0;

    csr.rdata = counter_hi( csr.addr ) ? read_val[63:32] : read_val[31:0];
  end

  //----------------------------------------------------------------------
  // Assertions
  //----------------------------------------------------------------------

`ifndef SYNTHESIS
  always_ff @( posedge clk ) begin
    if( !rst ) begin
      assert( !$isunknown( slot ) )
        else $error( "PerfCounters: issue slot is unknown" );
      assert( !load_resp | load_req | ( loads_outstanding != 0 ) )
        else $error( "PerfCounters: load response with no load outstanding" );
      assert( !load_req | load_resp | ( loads_outstanding != '1 ) )
        else $error( "PerfCounters: loads outstanding overflowed" );
      assert( count[PERF_INSTRET] <= count[PERF_SLOT_BASE + int'(SLOT_ISSUE)] )
        else $error( "PerfCounters: more instructions committed than issued" );
    end
  end
`endif

endmodule

`endif // HW_CSR_PERFCOUNTERS_V
