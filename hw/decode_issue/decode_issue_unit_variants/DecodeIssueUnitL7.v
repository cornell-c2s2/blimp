//========================================================================
// DecodeIssueUnitL7.v
//========================================================================
// An in-order, single-issue decoder with register renaming, barriers
// around CSR and trap instructions, store queue allocation for stores,
// and interrupts

`ifndef HW_DECODEISSUE_DECODEISSUEUNITVARIANTS_DECODEISSUEUNITL7_V
`define HW_DECODEISSUE_DECODEISSUEUNITVARIANTS_DECODEISSUEUNITL7_V

`ifndef SYNTHESIS
`include "asm/disassemble.v"
`endif

`include "defs/ISA.v"
`include "defs/PerfDefs.v"
`include "hw/decode_issue/InstDecoder.v"
`include "hw/decode_issue/ImmGen.v"
`include "hw/decode_issue/InstRouter.v"
`include "hw/decode_issue/Regfile.v"
`include "hw/decode_issue/RenameTable.v"
`include "hw/util/SeqAge.v"
`include "intf/F__DIntf.v"
`include "intf/D__XIntf.v"
`include "intf/CompleteNotif.v"
`include "intf/IntrNotif.v"
`include "intf/SquashNotif.v"
`include "intf/StoreQueueIntf.v"

import ISA::*;
import PerfDefs::*;

module DecodeIssueUnitL7 #(
  parameter p_num_pipes                                = 1,
  parameter p_num_phys_regs                            = 36,
  parameter rv_op_vec [p_num_pipes-1:0] p_pipe_subsets = '{default: p_tinyrv1},
  parameter p_commit_recovery = 1
) (
  input  logic clk,
  input  logic rst,

  //----------------------------------------------------------------------
  // F <-> D Interface
  //----------------------------------------------------------------------

  F__DIntf.D_intf F,

  //----------------------------------------------------------------------
  // D <-> X Interface
  //----------------------------------------------------------------------

  D__XIntf.D_intf Ex [p_num_pipes-1:0],

  //----------------------------------------------------------------------
  // Completion Notification
  //----------------------------------------------------------------------

  CompleteNotif.sub complete,

  //----------------------------------------------------------------------
  // Commit Notification
  //----------------------------------------------------------------------

  CommitNotif.sub commit,

  //----------------------------------------------------------------------
  // Squash Notification (one to request, one to receive)
  //----------------------------------------------------------------------

  SquashNotif.pub squash_pub,
  SquashNotif.sub squash_sub,

  //----------------------------------------------------------------------
  // Store Queue Allocation
  //----------------------------------------------------------------------

  StoreQueueIntf.D_intf sq,

  //----------------------------------------------------------------------
  // Interrupt Notification
  //----------------------------------------------------------------------
  // A pending interrupt issues in place of the instruction in decode

  IntrNotif.sub intr,

  //----------------------------------------------------------------------
  // Performance
  //----------------------------------------------------------------------
  // Where this cycle's issue slot went

  output perf_slot_t perf_slot,

  input logic debug_stall
);

  localparam p_seq_num_bits   = F.p_seq_num_bits;
  localparam p_phys_addr_bits = $clog2( p_num_phys_regs );
  
  //----------------------------------------------------------------------
  // Pipeline registers for F interface
  //----------------------------------------------------------------------

  typedef struct packed {
    logic                      val;
    logic               [31:0] inst;
    logic               [31:0] pc;
    logic [p_seq_num_bits-1:0] seq_num;
  } F_input;

  F_input F_reg;
  F_input F_reg_next;
  logic   F_xfer;
  logic   X_xfer;

  logic should_squash;

  always_ff @( posedge clk ) begin
    if ( rst )
      F_reg <= '{ val: 1'b0, inst: '0, pc: '0, seq_num: '0 };
    else
      F_reg <= F_reg_next;
  end

  always_comb begin
    F_xfer = F.val & F.rdy;

    if( p_commit_recovery && squash_sub.val )
      F_reg_next = '0;
    else if ( F_xfer )
      F_reg_next = '{ val: 1'b1, inst: F.inst, pc: F.pc, seq_num: F.seq_num };
    else if ( X_xfer | should_squash )
      F_reg_next = '{ val: 1'b0, inst: '0, pc: '0, seq_num: '0 };
    else
      F_reg_next = F_reg;
  end

  //----------------------------------------------------------------------
  // Instantiate Decoder, Regfile, ImmGen
  //----------------------------------------------------------------------

  logic       decoder_val;
  rv_uop      decoder_uop;
  logic [4:0] decoder_raddr0;
  logic [4:0] decoder_raddr1;
  logic [4:0] decoder_waddr;
  logic       decoder_wen;
  rv_imm_type decoder_imm_sel;
  logic       decoder_op1_sel;
  logic       decoder_op2_sel;
  logic [1:0] decoder_jal;
  logic       decoder_op3_sel;
  logic       decoder_serialize;
  logic       decoder_store;
  
  InstDecoder decoder (
    .val       (decoder_val),
    .inst      (F_reg.inst),
    .intr      (intr.val),
    .uop       (decoder_uop),
    .raddr0    (decoder_raddr0),
    .raddr1    (decoder_raddr1),
    .waddr     (decoder_waddr),
    .wen       (decoder_wen),
    .imm_sel   (decoder_imm_sel),
    .op1_sel   (decoder_op1_sel),
    .op2_sel   (decoder_op2_sel),
    .jal       (decoder_jal),
    .op3_sel   (decoder_op3_sel),
    .serialize (decoder_serialize),
    .store     (decoder_store)
  );

  logic [31:0] rdata0, rdata1;

  logic [p_phys_addr_bits-1:0] alloc_preg, alloc_ppreg;
  logic                        alloc_rdy;
  logic [p_phys_addr_bits-1:0] lookup_preg    [2];
  logic                        lookup_pending [2];

  RenameTable #(
    .p_num_phys_regs (p_num_phys_regs),
    .p_commit_recovery (p_commit_recovery)
  ) rename_table (
    .recover        (squash_sub.val),
    .clk            (clk),
    .rst            (rst),

    .alloc_areg     (decoder_waddr),
    .alloc_preg     (alloc_preg),
    .alloc_ppreg    (alloc_ppreg),
    .alloc_en       (alloc_rdy & decoder_wen & X_xfer & !should_squash),
    .alloc_rdy      (alloc_rdy),

    .lookup_areg    ({decoder_raddr1, decoder_raddr0}),
    .lookup_preg    (lookup_preg),
    .lookup_pending (lookup_pending),
    .lookup_en      ({1'b1, 1'b1}),

    .complete       (complete),
    .commit         (commit)
  );

  Regfile #(
    .p_entry_bits (32),
    .p_num_regs   (p_num_phys_regs)
  ) regfile (
    .clk                (clk),
    .rst                (rst),
    .raddr              (lookup_preg),
    .rdata              ({rdata1, rdata0}),
    .waddr              (complete.preg),
    .wdata              (complete.wdata),
    .wen                (complete.wen & complete.val)
  );

  logic stall_pending;
  assign stall_pending = (decoder_wen & (decoder_waddr != 0) & !alloc_rdy) |
                         lookup_pending[0] | lookup_pending[1] |
                         ( decoder_store & !sq.alloc_rdy );

  //----------------------------------------------------------------------
  // Store queue allocation
  //----------------------------------------------------------------------
  // A store allocates the store queue's tail entry when it issues

  assign sq.alloc_val     = X_xfer & decoder_store & !should_squash;
  assign sq.alloc_seq_num = F_reg.seq_num;

  logic [31:0] imm;

  ImmGen imm_gen (
    .inst    (F_reg.inst),
    .imm_sel (decoder_imm_sel),
    .imm     (imm)
  );

  //----------------------------------------------------------------------
  // Squashing
  //----------------------------------------------------------------------

  logic [31:0] jump_target;
  always_comb begin
    case( decoder_jal )
      2'd1:    jump_target = F_reg.pc + imm;                // JAL
      2'd2:    jump_target = (rdata0 + imm) & 32'hFFFFFFFE; // JALR
      default: jump_target = 'x;
    endcase
  end

  logic squash_sent;
  always_ff @( posedge clk ) begin
    if( rst )
      squash_sent <= 1'b0;
    else if( F_xfer )
      squash_sent <= 1'b0;
    else if( squash_pub.val )
      squash_sent <= 1'b1;
  end

  assign squash_pub.val     = !p_commit_recovery & (decoder_jal != 0) &
                              F_reg.val & !squash_sent & !stall_pending;
  assign squash_pub.target  = jump_target;
  assign squash_pub.seq_num = F_reg.seq_num;

  //----------------------------------------------------------------------
  // Determine whether we need to squash ourself
  //----------------------------------------------------------------------
  
  SeqAge seq_age (
    .*
  );

  assign should_squash = squash_sub.val &
                         (p_commit_recovery | seq_age.is_older( squash_sub.seq_num, F_reg.seq_num ));

  //----------------------------------------------------------------------
  // Serialization barriers
  //----------------------------------------------------------------------
  // A serializing instruction is the only instruction in flight while it
  // executes
  //
  //  - Back barrier: stalls until all older instructions commit
  //  - Front barrier: stalls younger instructions until commit

  logic serial_in_decode;
  logic drained;
  logic serial_in_flight;

  assign serial_in_decode = F_reg.val & decoder_val & decoder_serialize;
  assign drained          = ( F_reg.seq_num == seq_age.oldest_seq_num );

  always_ff @( posedge clk ) begin
    if( rst | (p_commit_recovery & squash_sub.val) )
      serial_in_flight <= 1'b0;
    else if( X_xfer & decoder_serialize )
      serial_in_flight <= 1'b1;
    else if( commit.val )
      serial_in_flight <= 1'b0;
  end

  //----------------------------------------------------------------------
  // Route the instruction (set val/rdy for pipes) based on uop
  //----------------------------------------------------------------------

  logic route_val;
  assign route_val = F_reg.val & !stall_pending & decoder_val & !should_squash &
                     ( !decoder_serialize | drained );

  InstRouter #(p_num_pipes, p_pipe_subsets) inst_router (
    .uop   (decoder_uop),
    .val   (route_val),
    .Ex    (Ex),
    .xfer  (X_xfer)
  );

  assign F.rdy = !(p_commit_recovery & squash_sub.val) &
                 ~debug_stall                            &
                 ~serial_in_flight                       &
                 ~( serial_in_decode & ~should_squash )  &
                 ((X_xfer & !stall_pending & decoder_val) | 
                 should_squash                           |
                 (!F_reg.val));

  //----------------------------------------------------------------------
  // Performance
  //----------------------------------------------------------------------
  // Recovery lasts from a squash until the first instruction on the new
  // path reaches decode. A word that does not decode can only be on the
  // wrong path, since fetch runs ahead of a taken branch until it commits

  logic recovering;

  always_ff @( posedge clk ) begin
    if( rst )
      recovering <= 1'b0;
    else if( squash_sub.val )
      recovering <= 1'b1;
    else if( F_reg.val )
      recovering <= 1'b0;
  end

  always_comb begin
    if( X_xfer )
      perf_slot = SLOT_ISSUE;
    else if( squash_sub.val | ( recovering & !F_reg.val ) )
      perf_slot = SLOT_RECOVERY;
    else if( serial_in_flight | ( serial_in_decode & !drained ) )
      perf_slot = SLOT_SERIAL;
    else if( !F_reg.val )
      perf_slot = SLOT_FETCH;
    else if( !decoder_val )
      perf_slot = SLOT_RECOVERY;
    else if( lookup_pending[0] | lookup_pending[1] )
      perf_slot = SLOT_OPERAND;
    else if( decoder_wen & ( decoder_waddr != 0 ) & !alloc_rdy )
      perf_slot = SLOT_PREG;
    else if( decoder_store & !sq.alloc_rdy )
      perf_slot = SLOT_SQ;
    else
      perf_slot = SLOT_PIPE;
  end

`ifndef SYNTHESIS
  always_ff @( posedge clk ) begin
    if( !rst ) begin
      assert( ( perf_slot != SLOT_FETCH ) | F.rdy | debug_stall )
        else $error( "DecodeIssueUnitL7: fetch bubble while decode was not ready" );
      assert( ( perf_slot != SLOT_PIPE ) | route_val )
        else $error( "DecodeIssueUnitL7: pipe stall for an instruction that was not routed" );
    end
  end
`endif

  //----------------------------------------------------------------------
  // Pass remaining signals to pipes
  //----------------------------------------------------------------------
  
  logic [31:0] op1, op2;

  always_comb begin
    if( intr.val )
      op1 = {27'b0,intr.cause};
    else if( decoder_op1_sel )
      op1 = {27'b0,F_reg.inst[19:15]};
    else
      op1 = rdata0;
    if( decoder_op2_sel )
      op2 = imm;
    else
      op2 = rdata1;
  end

  genvar k;
  generate
    for( k = 0; k < p_num_pipes; k = k + 1 ) begin: pipe_signals
      assign Ex[k].pc           = F_reg.pc;
      assign Ex[k].op1          = op1;
      assign Ex[k].op2          = op2;
      assign Ex[k].uop          = decoder_uop;
      assign Ex[k].waddr        = decoder_waddr;
      assign Ex[k].seq_num      = F_reg.seq_num;
      assign Ex[k].preg         = alloc_preg;
      assign Ex[k].ppreg        = alloc_ppreg;
      assign Ex[k].sq_idx       = sq.alloc_idx;

      always_comb begin
        if( p_commit_recovery && decoder_jal != 0 )
          Ex[k].op3.branch_imm = jump_target; // Resolved JAL/JALR target
        else if( decoder_op3_sel ) // Branch - need immediate
          Ex[k].op3.branch_imm = imm;
        else // Memory needs register data
          Ex[k].op3.mem_data = rdata1;
      end
    end
  endgenerate

  logic [p_seq_num_bits-1:0] unused_seq_num_bits;
  assign unused_seq_num_bits = complete.seq_num;

  //----------------------------------------------------------------------
  // Linetracing
  //----------------------------------------------------------------------

`ifndef SYNTHESIS  
  function int ceil_div_4( int val );
    return (val / 4) + ((val % 4) > 0 ? 1 : 0);
  endfunction

  function string trace(
    // verilator lint_off UNUSEDSIGNAL
    int trace_level
    // verilator lint_on UNUSEDSIGNAL
  );
    // Trace on issue: F.rdy stays low while a CSR is in decode
    if( X_xfer )
      trace = $sformatf("%x: %-30s", F_reg.seq_num,
                        intr.val ? "interrupt" : disassemble(F_reg.inst, F_reg.pc) );
    else
      trace = {(32 + ceil_div_4( p_seq_num_bits )){" "}};
  endfunction
`endif

endmodule

`endif // HW_DECODEISSUE_DECODEISSUEUNITVARIANTS_DECODEISSUEUNITL7_V
