//========================================================================
// rename_test.sv (test_top)
//========================================================================
// Only makes the clock, reset, interface, DUT and the test object.
//
//   +TEST=<name>   test class to run (see create_test in rename_pkg)
//   +seed=<n>      random seed (default 1); reruns with the same seed are
//                  identical
//
// NUM_PREGS (33..64) selects the suite at compile time:
//   33  one spare register: the free list is almost always empty
//   36  BLIMP's default
//   64  many spare registers: deep in-flight windows

module rename_test;

  import rename_pkg::*;

  parameter int NUM_PREGS = 36;

  initial begin
    if( ( NUM_PREGS < 33 ) || ( NUM_PREGS > 64 ) )
      $fatal( 1, "NUM_PREGS must be 33..64 (6-bit physical register numbers), got %0d",
              NUM_PREGS );
  end

  //----------------------------------------------------------------------
  // Clock, interface, DUT
  //----------------------------------------------------------------------

  logic clk = 0;
  always #5 clk = ~clk;

  rename_if rif( clk );

  CompleteNotif #( .p_seq_num_bits( 5 ), .p_phys_addr_bits( 6 ) ) complete_notif();
  CommitNotif   #( .p_seq_num_bits( 5 ), .p_phys_addr_bits( 6 ) ) commit_notif();

  assign complete_notif.val     = rif.complete_val;
  assign complete_notif.preg    = rif.complete_preg;
  assign complete_notif.waddr   = '0;
  assign complete_notif.wdata   = '0;
  assign complete_notif.wen     = rif.complete_val;
  assign complete_notif.seq_num = '0;

  assign commit_notif.val     = rif.commit_val;
  assign commit_notif.wen     = rif.commit_wen;
  assign commit_notif.waddr   = rif.commit_waddr;
  assign commit_notif.preg    = rif.commit_preg;
  assign commit_notif.ppreg   = rif.commit_ppreg;
  assign commit_notif.pc      = '0;
  assign commit_notif.wdata   = '0;
  assign commit_notif.seq_num = '0;

  RenameTable #(
    .p_num_phys_regs   ( NUM_PREGS ),
    .p_commit_recovery ( 1 )
  ) dut (
    .clk            ( clk ),
    .rst            ( rif.rst ),
    .recover        ( rif.recover ),
    .alloc_areg     ( rif.alloc_areg ),
    .alloc_preg     ( rif.alloc_preg ),
    .alloc_ppreg    ( rif.alloc_ppreg ),
    .alloc_en       ( rif.alloc_en ),
    .alloc_rdy      ( rif.alloc_rdy ),
    .lookup_areg    ( rif.lookup_areg ),
    .lookup_preg    ( rif.lookup_preg ),
    .lookup_pending ( rif.lookup_pending ),
    .lookup_en      ( rif.lookup_en ),
    .complete       ( complete_notif ),
    .commit         ( commit_notif )
  );

  //----------------------------------------------------------------------
  // State probes (read-only, for the monitor's per-cycle snapshot)
  //----------------------------------------------------------------------

  assign rif.free_vec[0]   = 1'b0;
  assign rif.rt_preg[0]    = '0;
  assign rif.rt_pending[0] = 1'b0;
  assign rif.art_preg[0]   = '0;

  generate
    for( genvar p = 1; p < 64; p++ ) begin : g_free
      if( p < NUM_PREGS ) assign rif.free_vec[p] = dut.free_list[p];
      else                assign rif.free_vec[p] = 1'b0;
    end
    for( genvar a = 1; a < 32; a++ ) begin : g_maps
      assign rif.rt_preg[a]    = dut.rename_table[a].preg;
      assign rif.rt_pending[a] = dut.rename_table[a].pending;
      assign rif.art_preg[a]   = dut.art.architectural_rename_table[a];
    end
  endgenerate

  //----------------------------------------------------------------------
  // Test
  //----------------------------------------------------------------------

  initial begin
    rename_env       env;
    rename_base_test test;
    string           test_name;
    int unsigned     seed = 1;

    void'( $value$plusargs( "seed=%d", seed ) );
    if( !$value$plusargs( "TEST=%s", test_name ) ) test_name = "test_random_reuse";
    process::self().srandom( seed );

    env  = new( rif, NUM_PREGS );
    void'( $value$plusargs( "timeout=%d", env.timeout_cycles ) );
    test = create_test( test_name, env, seed );
    if( test == null ) $fatal( 1, "unknown test '%s'", test_name );

    $display( "" );
    $display( "Running %s (seed %0d, %0d physical registers)", test_name, seed, NUM_PREGS );

    // Reset
    rif.rst = 1;
    repeat( 4 ) @( posedge clk );
    #1 rif.rst = 0;
    env.reset();

    test.run();

    if( env.sb.error_count != 0 ) $display( "FAILED: %0d errors", env.sb.error_count );
    $finish;
  end

endmodule
