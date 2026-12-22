//========================================================================
// BlimpV10.v
//========================================================================
// A top-level implementation of the Blimp processor with support for
// RV32IM, CSR instructions, ECALL/EBREAK and MRET, and timer and software
// interrupts, with stores buffered until commit (store queue and completed
// store buffer) and execute units that can be squashed

`ifndef HW_TOP_BLIMPV10_V
`define HW_TOP_BLIMPV10_V

`include "defs/UArch.v"
`include "hw/fetch/fetch_unit_variants/FetchUnitL3.v"
`include "hw/decode_issue/decode_issue_unit_variants/DecodeIssueUnitL7.v"
`include "hw/execute/ExQueue.v"
`include "hw/execute/execute_units_l10/ALUL10.v"
`include "hw/execute/execute_units_l10/IterativeMulDivRemL10.v"
`include "hw/execute/execute_units_l10/LoadStoreUnitL10.v"
`include "hw/execute/execute_units_l6/ControlFlowUnitL6.v"
`include "hw/execute/execute_units_l9/CSR.v"
`include "hw/csr/CSRFile.v"
`include "hw/csr/PerfCounters.v"
`include "hw/squash/SquashUnitL1.v"
`include "hw/writeback_commit/writeback_commit_unit_variants/WritebackCommitUnitL5.v"
`include "intf/MemIntf.v"
`include "intf/F__DIntf.v"
`include "intf/D__XIntf.v"
`include "intf/X__WIntf.v"
`include "intf/CompleteNotif.v"
`include "intf/CommitNotif.v"
`include "intf/SquashNotif.v"
`include "intf/InstTraceNotif.v"
`include "types/ArchTrace.v"
`include "intf/CSRIntf.v"
`include "intf/CSRNotif.v"
`include "intf/IntrNotif.v"
`include "intf/StoreQueueIntf.v"
`include "intf/CompletedStoreBufferIntf.v"

// queues.sv also defines modules that are not used here, and has an
// unused internal signal
// verilator lint_off MULTITOP
// verilator lint_off UNUSEDSIGNAL
`include "ip/cmn/rtl/queues.sv"
// verilator lint_on UNUSEDSIGNAL
// verilator lint_on MULTITOP

module BlimpV10 #(
  parameter p_opaq_bits     = 8,
  parameter p_num_in_flight = 8,
  parameter p_seq_num_bits  = 5,
  parameter p_num_phys_regs = 36,
  parameter p_sq_depth      = 4,
  parameter p_csb_depth     = 4
) (
  input logic clk,
  input logic rst,

  //----------------------------------------------------------------------
  // Instruction Memory
  //----------------------------------------------------------------------

  MemIntf.client inst_mem,

  //----------------------------------------------------------------------
  // Data Memory
  //----------------------------------------------------------------------
  // data_mem serves loads; store_mem serves committed stores

  MemIntf.client data_mem,
  MemIntf.client store_mem,

  //----------------------------------------------------------------------
  // Interrupts
  //----------------------------------------------------------------------

  input logic mtip, // Timer
  input logic msip, // Software

  //----------------------------------------------------------------------
  // Instruction Trace
  //----------------------------------------------------------------------

  InstTraceNotif.pub inst_trace,
  input logic inst_trace_deq_rdy,
  
  //----------------------------------------------------------------------
  // Debug
  //----------------------------------------------------------------------
  
  input logic debug // 0 = normal operation, 1 = debug mode
);

  localparam p_num_pipes = 5;
  localparam p_phys_addr_bits = $clog2( p_num_phys_regs );
  localparam p_sq_idx_bits    = $clog2( p_sq_depth );

  //----------------------------------------------------------------------
  // Interfaces
  //----------------------------------------------------------------------

  F__DIntf #(
    .p_seq_num_bits (p_seq_num_bits)
  ) f__d_intf();

  D__XIntf #(
    .p_seq_num_bits   (p_seq_num_bits),
    .p_phys_addr_bits (p_phys_addr_bits),
    .p_sq_idx_bits    (p_sq_idx_bits)
  ) d__x_intfs[p_num_pipes]();

  X__WIntf #(
    .p_seq_num_bits   (p_seq_num_bits),
    .p_phys_addr_bits (p_phys_addr_bits)
  ) x__w_intfs[p_num_pipes]();

  X__WIntf #(
    .p_seq_num_bits   (p_seq_num_bits),
    .p_phys_addr_bits (p_phys_addr_bits)
  ) buffer_intf();

  SquashNotif #(
    .p_seq_num_bits (p_seq_num_bits)
  ) squash_arb_notif [4]();

  SquashNotif #(
    .p_seq_num_bits (p_seq_num_bits)
  ) squash_gnt_notif();
  
  CompleteNotif #(
    .p_seq_num_bits   (p_seq_num_bits),
    .p_phys_addr_bits (p_phys_addr_bits)
  ) complete_notif();

  CommitNotif #(
    .p_seq_num_bits   (p_seq_num_bits),
    .p_phys_addr_bits (p_phys_addr_bits)
  ) commit_notif();

  StoreQueueIntf #(
    .p_seq_num_bits (p_seq_num_bits),
    .p_sq_idx_bits  (p_sq_idx_bits)
  ) sq_intf();

  CompletedStoreBufferIntf csb_intf();

  CSRIntf csr_intf();

  CSRNotif #(
    .p_seq_num_bits (p_seq_num_bits)
  ) csr_notif();

  IntrNotif intr_notif();

  CSRIntf perf_intf();

  perf_slot_t perf_slot;

  logic [4:0] unused_complete_waddr;
  assign unused_complete_waddr = complete_notif.waddr;
  
  //----------------------------------------------------------------------
  // Debug
  //----------------------------------------------------------------------
  
  // The trace queue carries the full architectural trace (types/ArchTrace.v),
  // which the FL model fills the same way (fl/FLTrace.cpp)
  typedef arch_trace_t trace_msg_t;
  
  trace_msg_t trace_enq_msg;
  logic       trace_enq_val;
  logic       trace_enq_rdy;

  trace_msg_t trace_deq_msg;
  logic       trace_deq_val;
  logic       trace_deq_rdy;
  
  logic inst_in_pipeline;
  logic f__d_xfer;
  logic trace_queue_free_entry;
  logic debug_stall;

  assign f__d_xfer   = f__d_intf.val & f__d_intf.rdy;
  assign debug_stall = debug & (inst_in_pipeline | ~trace_queue_free_entry);
  
  // tracks when an instruction is in the pipeline from D to W
  always_ff @(posedge clk) begin
    if (rst) begin
      inst_in_pipeline <= 1'b0;
    end else begin
      if (f__d_xfer) begin
        inst_in_pipeline <= 1'b1;
      end else if (trace_enq_val & trace_enq_rdy) begin
        inst_in_pipeline <= 1'b0;
      end else begin
        inst_in_pipeline <= inst_in_pipeline;
      end
    end
  end

  // commit_notif, csr_notif and squash_arb_notif[2] all come from the ROB
  // head in the same cycle: WCU drives csr_notif from the commit event
  // record, and CSRFile drives squash[2] combinationally from csr_notif.
  //
  // - wen is masked with waddr != 0: the decoder can set wen for rd = x0,
  //   but an x0 write is not architectural (FLProc uses rd != 0)
  // - redirect covers only trap entry and MRET (squash[2]), as in FLProc.
  //   Commit-time branch/jump redirects (squash[3]) are left out: they are
  //   mispredict recovery, not architectural state, and the next retired
  //   PC already checks the target
  // - an interrupt commits with trap = 0, redirect = 1 and csr_cmd = INTR
  //   (5); the FL model does not take interrupts
  assign trace_enq_msg.pc               = commit_notif.pc;
  assign trace_enq_msg.gen_regs_wen     = commit_notif.wen & ( commit_notif.waddr != 5'd0 );
  assign trace_enq_msg.gen_regs_waddr   = commit_notif.waddr;
  assign trace_enq_msg.gen_regs_wdata   = commit_notif.wdata;
  assign trace_enq_msg.trap             = csr_notif.val & csr_notif.exc_val;
  assign trace_enq_msg.trap_cause       = csr_notif.exc_cause;
  assign trace_enq_msg.redirect_valid   = squash_arb_notif[2].val;
  assign trace_enq_msg.redirect_pc      = squash_arb_notif[2].target;
  assign trace_enq_msg.csr_action_valid = csr_notif.val;
  assign trace_enq_msg.csr_cmd          = csr_notif.cmd;
  assign trace_enq_msg.csr_addr         = csr_notif.addr;
  assign trace_enq_msg.csr_wdata        = csr_notif.wdata;
  assign trace_enq_val                  = commit_notif.val;

  assign trace_deq_rdy       = inst_trace_deq_rdy | ~debug;
  
  cmn_Queue #(
    .p_type      (`CMN_QUEUE_PIPE),
    .p_msg_nbits ($bits(trace_msg_t)),
    .p_num_msgs  (1)
  ) trace_queue (
    .clk              (clk),
    .reset            (rst),
    .enq_val          (trace_enq_val),
    .enq_rdy          (trace_enq_rdy),
    .enq_msg          (trace_enq_msg),
    .deq_val          (trace_deq_val),
    .deq_rdy          (trace_deq_rdy),
    .deq_msg          (trace_deq_msg),
    .num_free_entries (trace_queue_free_entry)
  );
  
  assign inst_trace.pc    = trace_deq_msg.pc;
  assign inst_trace.waddr = trace_deq_msg.gen_regs_waddr;
  assign inst_trace.wdata = trace_deq_msg.gen_regs_wdata;
  assign inst_trace.wen   = trace_deq_msg.gen_regs_wen;
  assign inst_trace.val   = trace_deq_val;
  assign inst_trace.arch  = trace_deq_msg;

  //----------------------------------------------------------------------
  // Units
  //----------------------------------------------------------------------

  parameter p_alu_subset = OP_ADD_VEC  |
                           OP_SUB_VEC  |
                           OP_AND_VEC  |
                           OP_OR_VEC   |
                           OP_XOR_VEC  |
                           OP_SLT_VEC  |
                           OP_SLTU_VEC |
                           OP_SRA_VEC  |
                           OP_SRL_VEC  |
                           OP_SLL_VEC  |
                           OP_LUI_VEC  |
                           OP_AUIPC_VEC;

  parameter p_m_subset   = OP_MUL_VEC    |
                           OP_MULH_VEC   |
                           OP_MULHU_VEC  |
                           OP_MULHSU_VEC |
                           OP_DIV_VEC    |
                           OP_DIVU_VEC   |
                           OP_REM_VEC    |
                           OP_REMU_VEC;

  parameter p_mem_subset = OP_LB_VEC  |
                           OP_LH_VEC  |
                           OP_LW_VEC  |
                           OP_LBU_VEC |
                           OP_LHU_VEC |
                           OP_SB_VEC  |
                           OP_SH_VEC  |
                           OP_SW_VEC;

  parameter p_ctrl_subset = OP_JAL_VEC  |
                            OP_JALR_VEC |
                            OP_BEQ_VEC  |
                            OP_BNE_VEC  |
                            OP_BLT_VEC  |
                            OP_BGE_VEC  |
                            OP_BLTU_VEC |
                            OP_BGEU_VEC;

  parameter p_csr_subset = OP_CSRRW_VEC  |
                           OP_CSRRS_VEC  |
                           OP_CSRRC_VEC  |
                           OP_CSRRWI_VEC |
                           OP_CSRRSI_VEC |
                           OP_CSRRCI_VEC |
                           OP_ECALL_VEC  |
                           OP_EBREAK_VEC |
                           OP_MRET_VEC   |
                           OP_INTR_VEC;

  FetchUnitL3 #(
    .p_max_in_flight (8)
  ) FU (
    .mem    (inst_mem),
    .D      (f__d_intf),
    .commit (commit_notif),
    .squash (squash_gnt_notif),
    .*
  );

  // Branches and jumps redirect at commit (p_commit_recovery), so every
  // squash comes from the committing instruction. DecodeIssueUnitL7,
  // ControlFlowUnitL6 and the commit unit's branch_squash must agree
  DecodeIssueUnitL7 #(
    .p_num_pipes       (p_num_pipes),
    .p_num_phys_regs   (p_num_phys_regs),
    .p_commit_recovery (1),
    .p_pipe_subsets ({
      p_alu_subset,  // ALU
      p_m_subset,    // M-Extension
      p_mem_subset,  // Memory
      p_ctrl_subset, // Control Flow
      p_csr_subset   // CSR and system instructions, interrupts
    })
  ) DIU (
    .F           (f__d_intf),
    .Ex          (d__x_intfs),
    .complete    (complete_notif),
    .squash_pub  (squash_arb_notif[0]),
    .squash_sub  (squash_gnt_notif),
    .commit      (commit_notif),
    .sq          (sq_intf),
    .intr        (intr_notif),
    .perf_slot   (perf_slot),
    .debug_stall (debug_stall),
    .clk         (clk),
    .rst         (rst)
  );

  ALUL10 ALU_XU (
    .D      (d__x_intfs[0]),
    .W      (buffer_intf),
    .squash (squash_gnt_notif),
    .commit (commit_notif),
    .*
  );

  ExQueue #(1) alu_buf (
    .in     (buffer_intf),
    .out    (x__w_intfs[0]),
    .squash (squash_gnt_notif),
    .commit (commit_notif),
    .*
  );

  IterativeMulDivRemL10 MUL_DIV_REM_XU (
    .D      (d__x_intfs[1]),
    .W      (x__w_intfs[1]),
    .squash (squash_gnt_notif),
    .commit (commit_notif),
    .*
  );

  LoadStoreUnitL10 #(
    .p_opaq_bits     (p_opaq_bits),
    .p_num_in_flight (p_num_in_flight)
  ) MEM_XU (
    .D      (d__x_intfs[2]),
    .W      (x__w_intfs[2]),
    .mem    (data_mem),
    .squash (squash_gnt_notif),
    .commit (commit_notif),
    .sq     (sq_intf),
    .csb    (csb_intf),
    .*
  );

  ControlFlowUnitL6 #(
    .p_commit_recovery (1)
  ) CTRL_XU (
    .D          (d__x_intfs[3]),
    .W          (x__w_intfs[3]),
    .squash     (squash_arb_notif[1]),
    .squash_sub (squash_gnt_notif),
    .commit     (commit_notif),
    .*
  );

  CSR CSR_XU (
    .D   (d__x_intfs[4]),
    .W   (x__w_intfs[4]),
    .CSR (csr_intf),
    .clk (clk),
    .rst (rst)
  );

  // WCU applies CSR writes and trap actions only at commit. CSRFile
  // redirects ECALL/EBREAK and interrupts to mtvec, and MRET to mepc,
  // through squash input 2.
  CSRFile csr_file (
    .csr       (csr_intf),
    .csr_notif (csr_notif),
    .squash    (squash_arb_notif[2]),
    .perf      (perf_intf),
    .mtip      (mtip),
    .msip      (msip),
    .intr      (intr_notif),
    .clk       (clk),
    .rst       (rst)
  );

  PerfCounters perf_counters (
    .slot          (perf_slot),
    .commit        (commit_notif.val),
    .complete      (complete_notif.val),
    .branch_squash (squash_arb_notif[3].val),
    .trap_squash   (squash_arb_notif[2].val),
    .load_req      (data_mem.req_val  & data_mem.req_rdy),
    .load_resp     (data_mem.resp_val & data_mem.resp_rdy),
    .csr           (perf_intf),
    .clk           (clk),
    .rst           (rst)
  );

  WritebackCommitUnitL5 #(
    .p_num_pipes (p_num_pipes),
    .p_sq_depth  (p_sq_depth),
    .p_csb_depth (p_csb_depth),
    .p_opaq_bits (p_opaq_bits)
  ) WCU (
    .Ex            (x__w_intfs),
    .complete      (complete_notif),
    .commit        (commit_notif),
    .csr_notif     (csr_notif),
    .squash        (squash_gnt_notif),
    .branch_squash (squash_arb_notif[3]),
    .sq            (sq_intf),
    .csb           (csb_intf),
    .store_mem     (store_mem),
    .clk           (clk),
    .rst           (rst)
  );

  // Squash sources: 0 = decode (JAL/JALR) and 1 = CFU (branches), both
  // idle with p_commit_recovery; 2 = CSRFile (traps, MRET); 3 = commit
  // unit (branches and jumps, at commit)
  SquashUnitL1 #(
    .p_num_arb (4)
  ) SU (
    .arb    (squash_arb_notif),
    .gnt    (squash_gnt_notif),
    .commit (commit_notif),
    .*
  );

  //----------------------------------------------------------------------
  // Linetracing
  //----------------------------------------------------------------------

`ifndef SYNTHESIS
  function string trace( int trace_level );
    trace = "";
    trace = {trace, FU.trace( trace_level )};
    trace = {trace, " | "};
    trace = {trace, DIU.trace( trace_level )};
    trace = {trace, " | "};
    trace = {trace, ALU_XU.trace( trace_level )};
    trace = {trace, " | "};
    trace = {trace, MUL_DIV_REM_XU.trace( trace_level )};
    trace = {trace, " | "};
    trace = {trace, MEM_XU.trace( trace_level )};
    trace = {trace, " | "};
    trace = {trace, CTRL_XU.trace( trace_level )};
    trace = {trace, " | "};
    trace = {trace, CSR_XU.trace( trace_level )};
    trace = {trace, " | "};
    trace = {trace, WCU.trace( trace_level )};
  endfunction
`endif

endmodule

`endif // HW_TOP_BLIMPV10_V
