//========================================================================
// CLINT.v
//========================================================================
// A core-local interruptor for one hart, which raises machine timer and
// software interrupts
//
//  Offset | Register
//  -------|--------------------------------------------
//  0x0000 | msip (bit 0)
//  0x4000 | mtimecmp (low word at 0x4000, high at 0x4004)
//  0xBFF8 | mtime    (low word at 0xBFF8, high at 0xBFFC)
//
// Other offsets read 0 and ignore writes

`ifndef HW_CLINT_CLINT_V
`define HW_CLINT_CLINT_V

`include "intf/MemIntf.v"

module CLINT #(
  parameter p_opaq_bits = 8
)(
  input  logic clk,
  input  logic rst,

  //----------------------------------------------------------------------
  // Memory Interfaces
  //----------------------------------------------------------------------
  // load only receives reads; store only receives writes

  MemIntf.server load,
  MemIntf.server store,

  //----------------------------------------------------------------------
  // Interrupts
  //----------------------------------------------------------------------

  output logic mtip,
  output logic msip
);

  localparam logic [15:2] MSIP_ADDR        = 14'(16'h0000 >> 2);
  localparam logic [15:2] MTIMECMP_LO_ADDR = 14'(16'h4000 >> 2);
  localparam logic [15:2] MTIMECMP_HI_ADDR = 14'(16'h4004 >> 2);
  localparam logic [15:2] MTIME_LO_ADDR    = 14'(16'hBFF8 >> 2);
  localparam logic [15:2] MTIME_HI_ADDR    = 14'(16'hBFFC >> 2);

  //----------------------------------------------------------------------
  // State
  //----------------------------------------------------------------------

  logic [63:0] mtime;
  logic [63:0] mtimecmp;

  function automatic logic [31:0] read_reg( input logic [15:2] addr );
    case( addr )
      MSIP_ADDR:        return { 31'b0, msip };
      MTIMECMP_LO_ADDR: return mtimecmp[31:0];
      MTIMECMP_HI_ADDR: return mtimecmp[63:32];
      MTIME_LO_ADDR:    return mtime[31:0];
      MTIME_HI_ADDR:    return mtime[63:32];
      default:          return 32'b0;
    endcase
  endfunction

  //----------------------------------------------------------------------
  // Loads
  //----------------------------------------------------------------------

  logic                   load_resp_val;
  logic [p_opaq_bits-1:0] load_opaque;
  logic            [31:0] load_addr;
  logic             [3:0] load_strb;
  logic            [31:0] load_data;

  assign load.req_rdy = !load_resp_val | load.resp_rdy;

  always_ff @( posedge clk ) begin
    if( rst )
      load_resp_val <= 1'b0;
    else if( load.req_rdy )
      load_resp_val <= load.req_val;
  end

  always_ff @( posedge clk ) begin
    if( load.req_val & load.req_rdy ) begin
      load_opaque <= load.req_msg.opaque;
      load_addr   <= load.req_msg.addr;
      load_strb   <= load.req_msg.strb;
      load_data   <= read_reg( load.req_msg.addr[15:2] );
    end
  end

  assign load.resp_val        = load_resp_val;
  assign load.resp_msg.op     = MEM_MSG_READ;
  assign load.resp_msg.opaque = load_opaque;
  assign load.resp_msg.addr   = load_addr;
  assign load.resp_msg.strb   = load_strb;
  assign load.resp_msg.data   = load_data;

  //----------------------------------------------------------------------
  // Stores
  //----------------------------------------------------------------------

  logic                   store_resp_val;
  logic [p_opaq_bits-1:0] store_opaque;
  logic            [31:0] store_addr;
  logic             [3:0] store_strb;

  assign store.req_rdy = !store_resp_val | store.resp_rdy;

  always_ff @( posedge clk ) begin
    if( rst )
      store_resp_val <= 1'b0;
    else if( store.req_rdy )
      store_resp_val <= store.req_val;
  end

  always_ff @( posedge clk ) begin
    if( store.req_val & store.req_rdy ) begin
      store_opaque <= store.req_msg.opaque;
      store_addr   <= store.req_msg.addr;
      store_strb   <= store.req_msg.strb;
    end
  end

  assign store.resp_val        = store_resp_val;
  assign store.resp_msg.op     = MEM_MSG_WRITE;
  assign store.resp_msg.opaque = store_opaque;
  assign store.resp_msg.addr   = store_addr;
  assign store.resp_msg.strb   = store_strb;
  assign store.resp_msg.data   = '0;

  //----------------------------------------------------------------------
  // Update
  //----------------------------------------------------------------------

  logic        write_en;
  logic [15:2] write_addr;
  logic [31:0] write_mask;
  logic [31:0] write_val;

  assign write_en   = store.req_val & store.req_rdy;
  assign write_addr = store.req_msg.addr[15:2];
  assign write_mask = { {8{store.req_msg.strb[3]}}, {8{store.req_msg.strb[2]}},
                        {8{store.req_msg.strb[1]}}, {8{store.req_msg.strb[0]}} };
  assign write_val  = ( store.req_msg.data     &  write_mask ) |
                      ( read_reg( write_addr ) & ~write_mask );

  always_ff @( posedge clk ) begin
    if( rst ) begin
      mtime    <= '0;
      mtimecmp <= '1; // No timer interrupt until software sets it
      mtip     <= 1'b0;
      msip     <= 1'b0;
    end else begin
      mtime <= mtime + 1;
      mtip  <= ( mtime >= mtimecmp );

      if( write_en ) begin
        case( write_addr )
          MSIP_ADDR:        msip            <= write_val[0];
          MTIMECMP_LO_ADDR: mtimecmp[31:0]  <= write_val;
          MTIMECMP_HI_ADDR: mtimecmp[63:32] <= write_val;
          MTIME_LO_ADDR:    mtime[31:0]     <= write_val;
          MTIME_HI_ADDR:    mtime[63:32]    <= write_val;
          default: ;
        endcase
      end
    end
  end

endmodule

`endif // HW_CLINT_CLINT_V
