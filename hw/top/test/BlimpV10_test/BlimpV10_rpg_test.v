//========================================================================
// BlimpV10_rpg_test.v
//========================================================================
// Runs one program from the random program generator (tools/rpg) on
// BlimpV10 and on the ISS, comparing every retirement in lockstep.
//
//   +prog=<file>        program written by tools/rpg/blimp_rpg.py
//   +trace_out=<file>   optional: write the RTL commit trace (for coverage)
//   +max_cycles=<n>     optional: timeout (default 2000000)
//   +full_arch          compare the full arch payload (trap, redirect, CSR);
//                       BlimpV10 does not drive it yet, see next_dut_trace
//   +no_rename_check    turn off the per-cycle rename check (below)
//
// Rename check: while the program runs, the rename testbench's monitor,
// scoreboard and coverage (hw/decode_issue/test/rename) watch
// DIU.rename_table every cycle: free list, both maps, pending bits,
// renames, stalls, writebacks, commits and flush recovery, against the
// rename model. Any error fails the run.
//
// Program file lines:
//   asm  <hex addr> <instruction text>
//   data <hex addr> <hex word>
//   end  <hex addr>      PC of the final instruction (a jump to itself)
//   rtl_only_data <hex addr> <hex word>   self-test: RTL memory only
//   # comment
//
// On the first retirement that differs from the ISS the test prints the
// instruction index, PC, the instruction text, both traces, and stops.
// The run ends once the end-marker instruction has retired and matched,
// so every instruction before it has been compared.

`include "hw/top/test/BlimpV10TestHarness.v"

// The rename check uses class-based SystemVerilog (mailboxes, covergroups),
// so it is left out when Verilator processes this file (its lint step).
`ifndef VERILATOR
  `define RPG_RENAME_CHECK
  `include "hw/decode_issue/test/rename/test_sv/core/rename_core_checker.sv"
`endif

module BlimpV10TestSuite_rpg #(
  parameter p_suite_num     = 0,
  parameter p_opaq_bits     = 8,
  parameter p_seq_num_bits  = 5,
  parameter p_num_phys_regs = 36,

  parameter p_mem_send_intv_delay = 1,
  parameter p_mem_recv_intv_delay = 1
);
  string suite_name = $sformatf( "%0d: BlimpV10TestSuite_rpg_%0d_%0d_%0d_%0d_%0d",
                                 p_suite_num, p_opaq_bits, p_seq_num_bits,
                                 p_num_phys_regs,
                                 p_mem_send_intv_delay, p_mem_recv_intv_delay );

  BlimpV10TestHarness #(
    .p_check_fl            (1),
    .p_opaq_bits           (p_opaq_bits),
    .p_seq_num_bits        (p_seq_num_bits),
    .p_num_phys_regs       (p_num_phys_regs),
    .p_mem_send_intv_delay (p_mem_send_intv_delay),
    .p_mem_recv_intv_delay (p_mem_recv_intv_delay)
  ) h();

  //----------------------------------------------------------------------
  // Rename check: drive the rename testbench's interface from the core
  //----------------------------------------------------------------------
  // The monitor reads rename_if exactly as in the unit bench; here the
  // signals come from DIU.rename_table and the decode stage around it.
  //
  //   rename attempt  decode holds a valid, decodable instruction that is
  //                   not being squashed, and it either issues (X_xfer) or
  //                   is held only because no physical register is free.
  //                   Instructions without a destination issue as an x0
  //                   rename (the decoder gives them waddr 0), so their
  //                   source lookups are checked too.
  //   flush cause     squash input 2 (CSRFile: traps, mret, interrupts) is
  //                   a trap; anything else is a branch/jump redirect.

  bit rename_check    = 1;
  bit rename_check_en = 0;

`ifdef RPG_RENAME_CHECK
  rename_if rif( h.clk );

  assign rif.rst = h.rst | !rename_check_en;

  assign rif.alloc_en = h.dut.DIU.F_reg.val & h.dut.DIU.decoder_val &
                        !h.dut.DIU.should_squash &
                        ( h.dut.DIU.X_xfer |
                          ( h.dut.DIU.decoder_wen & ( h.dut.DIU.decoder_waddr != 0 ) &
                            !h.dut.DIU.rename_table.alloc_rdy ) );
  assign rif.alloc_areg  = h.dut.DIU.rename_table.alloc_areg;
  assign rif.alloc_rdy   = h.dut.DIU.rename_table.alloc_rdy;
  assign rif.alloc_preg  = 6'( h.dut.DIU.rename_table.alloc_preg );
  assign rif.alloc_ppreg = 6'( h.dut.DIU.rename_table.alloc_ppreg );

  for( genvar s = 0; s < 2; s++ ) begin : g_lookup
    assign rif.lookup_en[s]      = 1'b1;
    assign rif.lookup_areg[s]    = h.dut.DIU.rename_table.lookup_areg[s];
    assign rif.lookup_preg[s]    = 6'( h.dut.DIU.rename_table.lookup_preg[s] );
    assign rif.lookup_pending[s] = h.dut.DIU.rename_table.lookup_pending[s];
  end

  assign rif.complete_val  = h.dut.complete_notif.val;
  assign rif.complete_preg = 6'( h.dut.complete_notif.preg );

  assign rif.commit_val   = h.dut.commit_notif.val;
  assign rif.commit_wen   = h.dut.commit_notif.wen;
  assign rif.commit_waddr = h.dut.commit_notif.waddr;
  assign rif.commit_preg  = 6'( h.dut.commit_notif.preg );
  assign rif.commit_ppreg = 6'( h.dut.commit_notif.ppreg );

  assign rif.recover       = h.dut.DIU.rename_table.recover;
  assign rif.recover_cause = h.dut.squash_arb_notif[2].val ? 2'd2 : 2'd1;

  // State probes, as in the unit bench's test_top
  assign rif.free_vec[0]   = 1'b0;
  assign rif.rt_preg[0]    = '0;
  assign rif.rt_pending[0] = 1'b0;
  assign rif.art_preg[0]   = '0;

  for( genvar p = 1; p < 64; p++ ) begin : g_free
    if( p < p_num_phys_regs )
      assign rif.free_vec[p] = h.dut.DIU.rename_table.free_list[p];
    else
      assign rif.free_vec[p] = 1'b0;
  end
  for( genvar a = 1; a < 32; a++ ) begin : g_maps
    assign rif.rt_preg[a]    = 6'( h.dut.DIU.rename_table.rename_table[a].preg );
    assign rif.rt_pending[a] = h.dut.DIU.rename_table.rename_table[a].pending;
    assign rif.art_preg[a]   = 6'( h.dut.DIU.rename_table.art.architectural_rename_table[a] );
  end

  rename_core_checker #( .NUM_PREGS( p_num_phys_regs ) ) rename_chk( rif );
`endif

  string       inst_text [logic [31:0]];  // pc -> instruction, for reports
  int unsigned n_asm, n_data;
  logic [31:0] end_pc;                     // retirement that ends the run
  bit          have_end;

  // Every suite's TestUtils counts cycles even when the suite is not
  // selected, so +max_cycles applies to all of them.
  int unsigned max_cycles = 2000000;
  initial begin
    void'( $value$plusargs( "max_cycles=%d", max_cycles ) );
    #1 h.t.timeout = max_cycles;   // after the harness sets its default
  end

  //----------------------------------------------------------------------
  // Load the program file into the RTL memory and the ISS
  //----------------------------------------------------------------------

  task automatic load_program( input string path, output bit ok );
    int          fd;
    string       line, kind, text;
    logic [31:0] addr, word;
    int          sp;

    ok       = 0;
    n_asm    = 0;
    n_data   = 0;
    have_end = 0;
    inst_text.delete();

    fd = $fopen( path, "r" );
    if( fd == 0 ) begin
      $display( "\n  rpg: cannot open program file '%s'", path );
      return;
    end

    while( $fgets( line, fd ) != 0 ) begin
      if( ( line.len() == 0 ) || ( line[0] == "#" ) || ( line[0] == "\n" ) ) continue;
      if( $sscanf( line, "%s %h", kind, addr ) != 2 ) continue;

      if( kind == "asm" ) begin
        // Instruction text: everything after the second token.
        sp = 0;
        for( int i = 0, f = 0; i < line.len(); i++ )
          if( line[i] == " " ) begin
            f++;
            if( f == 2 ) begin sp = i + 1; break; end
          end
        text = line.substr( sp, line.len() - 1 );
        if( ( text.len() > 0 ) && ( text[text.len() - 1] == "\n" ) )
          text = text.substr( 0, text.len() - 2 );
        h.asm( addr, text );
        inst_text[addr] = text;
        n_asm++;
      end else if( kind == "end" ) begin
        end_pc   = addr;
        have_end = 1;
      end else if( kind == "rtl_only_data" ) begin
        // Self-test only: a word the ISS never sees, so a load of it must
        // be reported as a mismatch (proves the comparison can fail).
        void'( $sscanf( line, "%s %h %h", kind, addr, word ) );
        h.fl_mem.init_mem( addr, word );
      end else if( kind == "data" ) begin
        void'( $sscanf( line, "%s %h %h", kind, addr, word ) );
        h.data( addr, word );
        n_data++;
      end
    end
    $fclose( fd );
    ok = ( n_asm > 0 ) && have_end;
    if( !have_end ) $display( "\n  rpg: program file has no 'end <addr>' line" );
  endtask

  //----------------------------------------------------------------------
  // Lockstep comparison
  //----------------------------------------------------------------------

  // BlimpV10 publishes only the legacy trace fields (pc, waddr, wdata,
  // wen); it does not drive the expanded arch payload (trap, redirect, CSR
  // action) that BlimpV9_csr does. +full_arch compares the whole payload
  // once V10 drives it. Without it, traps and mret are still checked by
  // retirement order: their PC and "no register write" must match, and the
  // next retirement's PC proves the redirect target.
  bit full_arch = 0;

  // Wait for the next RTL retirement (same sampling as ArchTraceSub).
  task automatic next_dut_trace( output arch_trace_t tr );
    logic v;
    do begin
      #2 begin
        if( full_arch ) tr = h.inst_trace_notif.arch;
        else begin
          tr                = '0;
          tr.pc             = h.inst_trace_notif.pc;
          tr.gen_regs_wen   = h.inst_trace_notif.wen && ( h.inst_trace_notif.waddr != 0 );
          tr.gen_regs_waddr = h.inst_trace_notif.waddr;
          tr.gen_regs_wdata = h.inst_trace_notif.wdata;
        end
        v = h.inst_trace_notif.val;
      end
      @( posedge h.clk );
      #1;
    end while( !v );
  endtask

  // Field-by-field comparison with the same validity rules as ArchTraceSub.
  function automatic string diff( arch_trace_t d, arch_trace_t g );
    diff = "";
    if( d.pc !== g.pc ) diff = { diff, " pc" };
    if( d.gen_regs_wen !== g.gen_regs_wen ) diff = { diff, " wen" };
    else if( g.gen_regs_wen ) begin
      if( d.gen_regs_waddr !== g.gen_regs_waddr ) diff = { diff, " waddr" };
      if( d.gen_regs_wdata !== g.gen_regs_wdata ) diff = { diff, " wdata" };
    end
    if( !full_arch ) return diff;
    if( d.trap !== g.trap ) diff = { diff, " trap" };
    else if( g.trap && ( d.trap_cause !== g.trap_cause ) ) diff = { diff, " cause" };
    if( d.redirect_valid !== g.redirect_valid ) diff = { diff, " redirect" };
    else if( g.redirect_valid && ( d.redirect_pc !== g.redirect_pc ) ) diff = { diff, " redirect_pc" };
    if( d.csr_action_valid !== g.csr_action_valid ) diff = { diff, " csr_action" };
    else if( g.csr_action_valid ) begin
      if( d.csr_cmd !== g.csr_cmd ) diff = { diff, " csr_cmd" };
      else if( g.csr_cmd inside {3'd1, 3'd2, 3'd3} ) begin
        if( d.csr_addr  !== g.csr_addr  ) diff = { diff, " csr_addr" };
        if( d.csr_wdata !== g.csr_wdata ) diff = { diff, " csr_wdata" };
      end
    end
  endfunction

  function automatic string fmt( arch_trace_t tr );
    return $sformatf( "pc=%h wen=%0b x%0d=%h trap=%0b cause=%0d redirect=%0b->%h csr=%0b cmd=%0d addr=%h wdata=%h",
                      tr.pc, tr.gen_regs_wen, tr.gen_regs_waddr, tr.gen_regs_wdata,
                      tr.trap, tr.trap_cause, tr.redirect_valid, tr.redirect_pc,
                      tr.csr_action_valid, tr.csr_cmd, tr.csr_addr, tr.csr_wdata );
  endfunction

  task automatic test_case_rpg();
    string       prog, trace_path, d;
    int          trace_fd = 0;
    bit          ok;
    longint      idx = 0;
    arch_trace_t gold, dutt;
    int unsigned rename_errors = 0;

    h.t.test_case_begin( "test_case_rpg" );
    if( !h.t.run_test ) return;

    // The core has just left reset: start the rename check from the
    // reset state (the monitor's first sample is the next cycle).
`ifdef RPG_RENAME_CHECK
    rename_check = !$test$plusargs( "no_rename_check" );
`else
    rename_check = 0;
`endif
    if( rename_check ) begin
`ifdef RPG_RENAME_CHECK
      rename_chk.start();
`endif
      rename_check_en = 1;
    end

    if( !$value$plusargs( "prog=%s", prog ) ) begin
      $display( "\n  rpg: pass +prog=<file> (see tools/rpg)" );
      h.t.failed = 1;
      TestEnv::TestStatus::test_fail();
      h.t.test_case_end();
      return;
    end
    full_arch = $test$plusargs( "full_arch" );

    fl_reset();
    load_program( prog, ok );
    if( !ok ) begin
      h.t.failed = 1;
      TestEnv::TestStatus::test_fail();
      h.t.test_case_end();
      return;
    end
    $display( "\n  rpg: %s (%0d instructions, %0d data words)", prog, n_asm, n_data );

    if( $value$plusargs( "trace_out=%s", trace_path ) )
      trace_fd = $fopen( trace_path, "w" );

    // Lockstep: one ISS step, one RTL retirement, compare.
    while( fl_arch_trace( gold ) ) begin
      next_dut_trace( dutt );
      if( trace_fd != 0 )
        $fdisplay( trace_fd, "%0d %h %0b %0d %h %0b %0d %0b %h",
                   idx, dutt.pc, dutt.gen_regs_wen, dutt.gen_regs_waddr, dutt.gen_regs_wdata,
                   dutt.trap, dutt.trap_cause, dutt.redirect_valid, dutt.redirect_pc );
      d = diff( dutt, gold );
      if( d != "" ) begin
        $display( "\n  rpg: FIRST MISMATCH at retirement %0d (fields:%s)", idx, d );
        $display( "    instruction: %s", inst_text.exists( gold.pc ) ? inst_text[gold.pc] : "?" );
        $display( "    ISS: %s", fmt( gold ) );
        $display( "    RTL: %s", fmt( dutt ) );
        h.t.failed = 1;
        TestEnv::TestStatus::test_fail();
        break;
      end
      idx++;
      if( gold.pc == end_pc ) break;   // end marker compared: done
    end

    if( trace_fd != 0 ) $fclose( trace_fd );

`ifdef RPG_RENAME_CHECK
    if( rename_check ) begin
      rename_chk.finish( suite_name, rename_errors );
      rename_check_en = 0;
      if( rename_errors > 0 ) begin
        $display( "\n  rpg: rename check FAILED (%0d errors)", rename_errors );
        h.t.failed = 1;
        TestEnv::TestStatus::test_fail();
      end
    end
`endif

    if( !h.t.failed )
      $display( "\n  rpg: %0d retirements matched the ISS", idx );
    h.t.test_case_end();
  endtask

  task run_test_suite();
    h.t.test_suite_begin( suite_name );
    test_case_rpg();
  endtask
endmodule

module BlimpV10_rpg_test;
  // Suite 1: default parameters. Suite 2: 33 physical registers (one
  // spare, maximum rename pressure) and slower memory.
  BlimpV10TestSuite_rpg #(1)                 suite_1();
  BlimpV10TestSuite_rpg #(2, 8, 5, 33, 3, 2) suite_2();
  int s;

  initial begin
    test_bench_begin( `__FILE__ );
    s = get_test_suite();

    if( ( s <= 0 ) || ( s == 1 ) ) suite_1.run_test_suite();
    if( ( s <= 0 ) || ( s == 2 ) ) suite_2.run_test_suite();

    test_bench_end();
  end
endmodule
