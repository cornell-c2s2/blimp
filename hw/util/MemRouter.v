//========================================================================
// MemRouter.v
//========================================================================
// Routes the requests of one memory client to either memory or a
// memory-mapped peripheral, based on address
//
// Responses are returned in request order: a request waits for all earlier
// responses before switching destination

`ifndef HW_UTIL_MEMROUTER_V
`define HW_UTIL_MEMROUTER_V

`include "intf/MemIntf.v"

module MemRouter #(
  parameter logic [31:0] p_periph_base = 32'hF1000000,
  parameter logic [31:0] p_periph_mask = 32'hFFFF0000,
  parameter p_max_in_flight            = 16
)(
  input  logic clk,
  input  logic rst,

  //----------------------------------------------------------------------
  // Client to route
  //----------------------------------------------------------------------

  MemIntf.server client,

  //----------------------------------------------------------------------
  // Destinations
  //----------------------------------------------------------------------

  MemIntf.client mem,
  MemIntf.client periph
);

  localparam p_flight_bits = $clog2( p_max_in_flight + 1 );

  //----------------------------------------------------------------------
  // Keep track of in-flight requests
  //----------------------------------------------------------------------
  // All in-flight requests have the same destination

  logic [p_flight_bits-1:0] num_in_flight;
  logic                     flight_periph;

  logic req_periph;
  logic req_xfer;
  logic resp_xfer;

  assign req_periph = ( ( client.req_msg.addr & p_periph_mask ) == p_periph_base );
  assign req_xfer   = client.req_val  & client.req_rdy;
  assign resp_xfer  = client.resp_val & client.resp_rdy;

  always_ff @( posedge clk ) begin
    if( rst ) begin
      num_in_flight <= '0;
      flight_periph <= 1'b0;
    end else begin
      if( req_xfer )
        flight_periph <= req_periph;

      if( req_xfer & !resp_xfer )
        num_in_flight <= num_in_flight + 1;
      else if( !req_xfer & resp_xfer )
        num_in_flight <= num_in_flight - 1;
    end
  end

  //----------------------------------------------------------------------
  // Requests
  //----------------------------------------------------------------------

  logic req_ok;
  assign req_ok = ( num_in_flight == 0 ) |
                  ( ( req_periph == flight_periph ) &
                    ( num_in_flight != p_flight_bits'(p_max_in_flight) ) );

  assign mem.req_val    = client.req_val & req_ok & !req_periph;
  assign periph.req_val = client.req_val & req_ok &  req_periph;
  assign mem.req_msg    = client.req_msg;
  assign periph.req_msg = client.req_msg;

  assign client.req_rdy = req_ok & ( ( req_periph ) ? periph.req_rdy
                                                    : mem.req_rdy );

  //----------------------------------------------------------------------
  // Responses
  //----------------------------------------------------------------------

  assign client.resp_val = ( flight_periph ) ? periph.resp_val : mem.resp_val;
  assign client.resp_msg = ( flight_periph ) ? periph.resp_msg : mem.resp_msg;

  assign mem.resp_rdy    = client.resp_rdy & !flight_periph;
  assign periph.resp_rdy = client.resp_rdy &  flight_periph;

endmodule

`endif // HW_UTIL_MEMROUTER_V
