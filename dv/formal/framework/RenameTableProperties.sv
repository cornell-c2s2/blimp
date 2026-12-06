module RenameTableProperties #(
    parameter N = 36,
    parameter W = $clog2(N)
)(
    input logic clk,
    input logic rst,
    input logic [4:0] alloc_areg,
    input logic alloc_en,
    input logic alloc_rdy,
    input logic [4:0] lookup_areg [2],
    input logic [W-1:0] lookup_preg [2],
    input logic free_list [N-1:1]
);

    default clocking cb @(posedge clk);
    endclocking

`ifdef FORMAL_RESET_ONLY
    `include "RenameTableResetAssertions.svh"
`else
    default disable iff (rst);

    `include "RenameTableModel.svh"
    `include "RenameTableAssertions.svh"
    `include "RenameTableAssumptions.svh"
    `include "RenameTableCoverage.svh"
`endif

endmodule
