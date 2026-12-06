//========================================================================
// RespArbiter.v
//========================================================================
// Arbitrate between multiple memory responses

`ifndef FPGA_NET_RESPARBITER_V
`define FPGA_NET_RESPARBITER_V

`include "fpga/net/MemNetResp.v"
`include "hw/common/RRArb.v"

module RespArbiter #(
  parameter p_num_arb   = 3,
  parameter p_opaq_bits = 8
) (
  input  logic clk,
  input  logic rst,

  MemNetResp.client arb [p_num_arb],
  MemNetResp.server gnt
);

  // ---------------------------------------------------------------------
  // Use Round-Robin arbitration
  // ---------------------------------------------------------------------

  logic [p_num_arb-1:0] rr_req, rr_gnt;

  genvar i;
  generate
    for( i = 0; i < p_num_arb; i++ ) begin: PACK_VAL
      assign rr_req[i] = arb[i].val;
    end
  endgenerate

  RRArb #( p_num_arb ) rr_arb (
    .clk (clk),
    .rst (rst),
    .en  (gnt.rdy),
    .req (rr_req),
    .gnt (rr_gnt)
  );

  assign gnt.val = |rr_gnt;

  // ---------------------------------------------------------------------
  // Assign ready signals based on gnt
  // ---------------------------------------------------------------------

  logic [p_num_arb-1:0] arb_rdy;

  generate
    for( i = 0; i < p_num_arb; i++ ) begin: PACK_RDY
      assign arb[i].rdy = arb_rdy[i] & gnt.rdy;
    end
  endgenerate

  assign arb_rdy = rr_gnt;

  // ---------------------------------------------------------------------
  // Pass message based on gnt
  // ---------------------------------------------------------------------

  localparam p_msg_bits = 71 + p_opaq_bits; // Hardcode for now

  logic [p_msg_bits-1:0] arb_msgs [p_num_arb];

  generate
    for( i = 0; i < p_num_arb; i = i + 1 ) begin: PACK_MSG
      assign arb_msgs[i] = ( rr_gnt[i] ) ? arb[i].msg : '0;
    end
  endgenerate

  // OR-reduce explicitly (xsim 2019.2 mishandles unpacked-array .or())
  logic [p_msg_bits-1:0] arb_or [p_num_arb];
  assign arb_or[0] = arb_msgs[0];
  generate
    for( i = 1; i < p_num_arb; i = i + 1 ) begin: OR_CHAIN
      assign arb_or[i] = arb_or[i-1] | arb_msgs[i];
    end
  endgenerate
  assign gnt.msg = arb_or[p_num_arb-1];
endmodule

`endif // FPGA_NET_RESPARBITER_V
