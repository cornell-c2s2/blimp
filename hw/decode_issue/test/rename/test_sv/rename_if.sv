//========================================================================
// rename_if.sv
//========================================================================
// The single testbench interface for the rename stage. The driver writes
// the stimulus signals, the monitor reads everything through mon_cb, and
// test_top wires the signals to RenameTable's ports and probes.
//
// Widths are fixed (6-bit physical register numbers, up to 64 physical
// registers) so the virtual interface type used by the classes does not
// depend on a parameter. The number of physical registers in use is a
// runtime value passed to the classes.

`ifndef RENAME_IF_SV
`define RENAME_IF_SV

interface rename_if ( input logic clk );

  logic rst;

  // Rename (allocate one destination, look up two sources)
  logic       alloc_en;
  logic [4:0] alloc_areg;
  logic       alloc_rdy;
  logic [5:0] alloc_preg;
  logic [5:0] alloc_ppreg;

  logic       lookup_en      [2];
  logic [4:0] lookup_areg    [2];
  logic [5:0] lookup_preg    [2];
  logic       lookup_pending [2];

  // Writeback: clears the pending bit of one physical register
  logic       complete_val;
  logic [5:0] complete_preg;

  // Commit: frees the previous mapping and updates the architectural map
  logic       commit_val;
  logic       commit_wen;
  logic [4:0] commit_waddr;
  logic [5:0] commit_preg;
  logic [5:0] commit_ppreg;

  // Flush (squash at commit). recover_cause is sideband for the monitor:
  // 0 = none, 1 = branch/jump redirect, 2 = ecall/trap. In the full core
  // the monitor would derive it from the squash arbiter input that won.
  logic       recover;
  logic [1:0] recover_cause;

  // Read-only probes of RenameTable state (assigned in test_top). Bit i of
  // free_vec is free_list[i]; entry 0 of the maps is x0 and always 0.
  logic [63:0] free_vec;
  logic  [5:0] rt_preg    [32];
  logic        rt_pending [32];
  logic  [5:0] art_preg   [32];

  // The monitor samples just before each rising edge, so it sees this
  // cycle's inputs, the combinational outputs, and the pre-update state.
  clocking mon_cb @( posedge clk );
    default input #1step;
    input rst;
    input alloc_en, alloc_areg, alloc_rdy, alloc_preg, alloc_ppreg;
    input lookup_en, lookup_areg, lookup_preg, lookup_pending;
    input complete_val, complete_preg;
    input commit_val, commit_wen, commit_waddr, commit_preg, commit_ppreg;
    input recover, recover_cause;
    input free_vec, rt_preg, rt_pending, art_preg;
  endclocking

endinterface

`endif // RENAME_IF_SV
