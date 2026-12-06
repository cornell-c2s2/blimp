module RenameTableProperties #(
    parameter N = 36,
    parameter W = $clog2(N)
)(
    input logic clk,
    input logic rst,

    // Allocation
    input logic [4:0] alloc_areg,
    input logic [W-1:0] alloc_preg,
    input logic [W-1:0] alloc_ppreg,
    input logic alloc_en,
    input logic alloc_rdy,

    // Lookup
    input logic [4:0] lookup_areg [2],
    input logic [W-1:0] lookup_preg [2],
    input logic lookup_pending [2],
    input logic lookup_en [2],

    // Completion
    input logic complete_val,
    input logic [W-1:0] complete_preg,

    // Commit
    input logic free_val,
    input logic [W-1:0] free_ppreg,

    // Internal free list
    input logic free_list [N-1:1]
);

    localparam int NUM_ARCH_REGS = 32;

    default clocking cb @(posedge clk);
    endclocking

    default disable iff (rst);

`ifdef RENAME_TABLE_RESET_ONLY
    `include "RenameTableResetAssertions.svh"
`else
    wire alloc_xfer = alloc_en && alloc_rdy;

    `include "RenameTableModel.svh"
    `include "RenameTableAssertions.svh"
    `include "RenameTableAssumptions.svh"
    `include "RenameTableCoverage.svh"
`endif

endmodule
