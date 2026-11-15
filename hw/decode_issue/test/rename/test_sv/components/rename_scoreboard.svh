//========================================================================
// rename_scoreboard.svh
//========================================================================
// Collects one cycle of monitor transactions, then:
//
//   1. compares the DUT state snapshot with the model and checks the
//      invariants directly on the DUT state (every cycle):
//        - free list, speculative map, pending bits and architectural map
//          equal the model
//        - conservation: free + 31 committed mappings + in-flight writers
//          == physical registers P1..P(N-1)   (no leaked registers)
//        - no register is free while either map still uses it, and no
//          register is mapped twice   (no double frees, no aliasing)
//        - the cycle after a flush, the rename table equals the
//          ArchitecturalRenameTable and nothing is pending
//   2. checks this cycle's outputs against the model's expectations
//      (stall or accept, chosen preg, previous preg, source lookups)
//   3. checks that completes and commits are consistent (no stale or
//      duplicate writeback, commits in order, no double free)
//   4. applies the events to the model in RTL order.
//
// It also keeps statistics and an event log, so directed tests can
// confirm their scenario really happened (a test that never reaches its
// corner case should not pass silently).

class sb_record;
  mon_kind_e    kind;
  longint       cycle;
  bit     [4:0] areg;
  bit     [5:0] preg;
  bit     [5:0] ppreg;
  bit     [4:0] src_areg    [2];
  bit     [5:0] src_preg    [2];
  bit           src_pending [2];
  bit           wen;
  bit     [4:0] waddr;
  flush_cause_e cause;
  int unsigned  younger;      // MON_FLUSH: in-flight writers discarded
  int unsigned  free_before;  // free registers at the start of the cycle
endclass

class rename_scoreboard;

  mailbox #(rename_mon_txn) mon2sb;
  rename_model              model;

  // Knob: require the lowest-numbered free register to be chosen (the
  // RTL's priority encoder). Turn off to check only that the choice was
  // free, e.g. against a different allocator in a full-core run.
  bit          strict_alloc  = 1;
  int unsigned max_printed   = 20;

  int unsigned error_count   = 0;
  int unsigned check_count   = 0;

  // Statistics
  longint      n_cycles      = 0;
  int unsigned n_renames     = 0;   // accepted renames with a destination
  int unsigned n_x0_renames  = 0;
  int unsigned n_stalls      = 0;   // refused because the free list was empty
  int unsigned n_flush_blocked = 0; // refused because a flush was in progress
  int unsigned n_completes   = 0;
  int unsigned n_commits     = 0;
  int unsigned n_frees       = 0;
  int unsigned n_flushes     = 0;
  int unsigned max_inflight  = 0;

  sb_record      log [$];
  rename_mon_txn cyc [$];
  bit            after_flush = 0;

  function new( mailbox #(rename_mon_txn) mon2sb, int unsigned num_pregs );
    this.mon2sb = mon2sb;
    model       = new( num_pregs );
  endfunction

  function void reset();
    model.reset();
    error_count  = 0;
    check_count  = 0;
    n_cycles     = 0;
    n_renames    = 0;
    n_x0_renames = 0;
    n_stalls     = 0;
    n_flush_blocked = 0;
    n_completes  = 0;
    n_commits    = 0;
    n_frees      = 0;
    n_flushes    = 0;
    max_inflight = 0;
    after_flush  = 0;
    log.delete();
    cyc.delete();
  endfunction

  function void fail( longint cycle, string msg );
    error_count++;
    if( error_count <= max_printed )
      $error( "[rename_sb] cycle %0d: %s", cycle, msg );
    else if( error_count == max_printed + 1 )
      $display( "[rename_sb] further errors counted but not printed" );
  endfunction

  function void check( bit ok, longint cycle, string msg );
    check_count++;
    if( !ok ) fail( cycle, msg );
  endfunction

  //----------------------------------------------------------------------
  // 1. State snapshot and invariants
  //----------------------------------------------------------------------

  function void check_state( rename_mon_txn s );
    int unsigned n = model.num_pregs;
    int unsigned dut_free = 0;
    int          rt_owner  [64];
    int          art_owner [64];

    foreach( rt_owner[p] ) begin
      rt_owner[p]  = -1;
      art_owner[p] = -1;
    end

    // Free list
    for( int p = 0; p < 64; p++ ) begin
      bit exp = ( p >= 1 ) && ( p < n ) && model.free[p];
      if( s.free_vec[p] !== exp )
        check( 0, s.cycle, $sformatf( "free list P%0d is %0b, model %0b",
                                      p, s.free_vec[p], exp ) );
      dut_free += s.free_vec[p];
    end
    check_count++;

    // Maps against the model, plus aliasing and free-while-mapped checks
    for( int a = 1; a < 32; a++ ) begin
      bit [5:0] rp = s.rt_preg[a];
      bit [5:0] ap = s.art_preg[a];

      check( rp == model.spec_map[a], s.cycle,
        $sformatf( "rename table x%0d -> P%0d, model P%0d", a, rp, model.spec_map[a] ) );
      check( s.rt_pending[a] == model.pending[model.spec_map[a]], s.cycle,
        $sformatf( "pending bit of x%0d is %0b, model %0b", a, s.rt_pending[a],
                   model.pending[model.spec_map[a]] ) );
      check( ap == model.art[a], s.cycle,
        $sformatf( "architectural map x%0d -> P%0d, model P%0d", a, ap, model.art[a] ) );

      check( ( rp != 0 ) && ( rp < n ), s.cycle,
        $sformatf( "rename table x%0d maps to invalid P%0d", a, rp ) );
      check( ( ap != 0 ) && ( ap < n ), s.cycle,
        $sformatf( "architectural map x%0d maps to invalid P%0d", a, ap ) );

      if( rt_owner[rp] >= 0 )
        fail( s.cycle, $sformatf( "P%0d mapped by both x%0d and x%0d in the rename table",
                                  rp, rt_owner[rp], a ) );
      else rt_owner[rp] = a;
      if( art_owner[ap] >= 0 )
        fail( s.cycle, $sformatf( "P%0d mapped by both x%0d and x%0d in the architectural map",
                                  ap, art_owner[ap], a ) );
      else art_owner[ap] = a;

      if( s.free_vec[rp] )
        fail( s.cycle, $sformatf( "P%0d is free but the rename table maps x%0d to it", rp, a ) );
      if( s.free_vec[ap] )
        fail( s.cycle, $sformatf( "P%0d is free but the architectural map maps x%0d to it", ap, a ) );
    end

    // Conservation: every register P1..P(N-1) is exactly one of free,
    // committed (architectural map), or owned by an in-flight writer.
    check( dut_free + 31 + model.inflight.size() == n - 1, s.cycle,
      $sformatf( "conservation: free %0d + committed 31 + in flight %0d != %0d (%s)",
                 dut_free, model.inflight.size(), n - 1,
                 ( dut_free + 31 + model.inflight.size() < n - 1 ) ? "leaked register"
                                                                   : "register counted twice" ) );

    // The cycle after a flush: rename table == architectural map, and
    // no source is left waiting on a discarded writer.
    if( after_flush ) begin
      for( int a = 1; a < 32; a++ ) begin
        check( s.rt_preg[a] == s.art_preg[a], s.cycle,
          $sformatf( "after flush: rename table x%0d -> P%0d but architectural map -> P%0d",
                     a, s.rt_preg[a], s.art_preg[a] ) );
        check( !s.rt_pending[a], s.cycle,
          $sformatf( "after flush: x%0d still pending", a ) );
      end
      after_flush = 0;
    end
  endfunction

  //----------------------------------------------------------------------
  // One cycle
  //----------------------------------------------------------------------

  function void process_cycle();
    rename_mon_txn st, cmpl, cmt, fl, rn;
    sb_record      r;
    int unsigned   free_before;

    foreach( cyc[i] )
      case( cyc[i].kind )
        MON_STATE:    st   = cyc[i];
        MON_COMPLETE: cmpl = cyc[i];
        MON_COMMIT:   cmt  = cyc[i];
        MON_FLUSH:    fl   = cyc[i];
        MON_RENAME,
        MON_STALL:    rn   = cyc[i];
        default: ;
      endcase
    cyc.delete();
    n_cycles++;
    free_before = model.free_count();

    if( st != null ) check_state( st );

    // 2. Rename outputs, from the pre-update model state
    if( rn != null ) begin
      bit exp_rdy = ( fl == null ) && model.expect_rdy( rn.areg );
      bit got_rdy = ( rn.kind == MON_RENAME );

      check( got_rdy == exp_rdy, rn.cycle,
        $sformatf( "rename x%0d: alloc_rdy %0b, expected %0b (free %0d%s)", rn.areg,
                   got_rdy, exp_rdy, free_before, ( fl != null ) ? ", flushing" : "" ) );

      if( got_rdy ) begin
        if( rn.areg == 0 ) begin
          check( ( rn.preg == 0 ) && ( rn.ppreg == 0 ), rn.cycle,
            $sformatf( "x0 rename returned P%0d (prev P%0d), expected P0", rn.preg, rn.ppreg ) );
        end else begin
          check( ( rn.preg != 0 ) && ( rn.preg < model.num_pregs ) && model.free[rn.preg],
            rn.cycle, $sformatf( "rename x%0d got P%0d, which is not free", rn.areg, rn.preg ) );
          if( strict_alloc )
            check( int'( rn.preg ) == model.lowest_free(), rn.cycle,
              $sformatf( "rename x%0d got P%0d, expected lowest free P%0d",
                         rn.areg, rn.preg, model.lowest_free() ) );
          check( rn.ppreg == model.spec_map[rn.areg], rn.cycle,
            $sformatf( "rename x%0d previous mapping P%0d, expected P%0d",
                       rn.areg, rn.ppreg, model.spec_map[rn.areg] ) );
        end
      end

      // Lookups are combinational and happen whether or not we stall.
      for( int s = 0; s < 2; s++ ) begin
        bit [5:0] ep;
        bit       epend;
        if( !rn.src_valid[s] ) continue;
        model.expect_lookup( rn.src_areg[s], cmpl != null,
                             ( cmpl != null ) ? cmpl.preg : 6'd0, ep, epend );
        check( rn.src_preg[s] == ep, rn.cycle,
          $sformatf( "lookup %0d of x%0d -> P%0d, expected P%0d (youngest writer)",
                     s, rn.src_areg[s], rn.src_preg[s], ep ) );
        check( rn.src_pending[s] == epend, rn.cycle,
          $sformatf( "lookup %0d of x%0d pending %0b, expected %0b",
                     s, rn.src_areg[s], rn.src_pending[s], epend ) );
      end
    end

    // 3. Writeback consistency. P0 (no destination) is ignored.
    if( ( cmpl != null ) && ( cmpl.preg != 0 ) ) begin
      int i = model.find_inflight_preg( cmpl.preg );
      n_completes++;
      check( i >= 0, cmpl.cycle,
        $sformatf( "writeback of P%0d, which belongs to no in-flight instruction (stale or spurious)",
                   cmpl.preg ) );
      if( i >= 0 )
        check( !model.inflight[i].completed, cmpl.cycle,
          $sformatf( "P%0d written back twice", cmpl.preg ) );
      model.apply_complete( cmpl.preg );
    end

    // Commit consistency, then free and architectural update.
    if( cmt != null ) begin
      n_commits++;
      if( cmt.wen && ( cmt.waddr != 0 ) ) begin
        if( model.inflight.size() == 0 ) begin
          fail( cmt.cycle, $sformatf( "commit of x%0d with nothing in flight", cmt.waddr ) );
        end else begin
          rename_model::inflight_t h = model.inflight[0];
          check( ( h.areg == cmt.waddr ) && ( h.preg == cmt.preg ) && ( h.ppreg == cmt.ppreg ),
            cmt.cycle, $sformatf(
              "commit x%0d P%0d (prev P%0d) is not the oldest in-flight writer x%0d P%0d (prev P%0d)",
              cmt.waddr, cmt.preg, cmt.ppreg, h.areg, h.preg, h.ppreg ) );
          check( h.completed, cmt.cycle,
            $sformatf( "x%0d P%0d committed before it was written back", cmt.waddr, cmt.preg ) );
        end
        check( !model.free[cmt.ppreg], cmt.cycle,
          $sformatf( "double free: commit frees P%0d, which is already free", cmt.ppreg ) );
        model.apply_commit( cmt.wen, cmt.waddr, cmt.preg, cmt.ppreg );
        n_frees++;
        for( int a = 1; a < 32; a++ )
          if( ( model.spec_map[a] == cmt.ppreg ) || ( model.art[a] == cmt.ppreg ) )
            fail( cmt.cycle, $sformatf( "P%0d freed while x%0d still maps to it", cmt.ppreg, a ) );
      end
    end

    // 4. Rename takes effect (only if accepted; x0 changes nothing).
    if( ( rn != null ) && ( rn.kind == MON_RENAME ) ) begin
      if( rn.areg == 0 ) n_x0_renames++;
      else begin
        n_renames++;
        model.apply_rename( rn.areg, rn.preg );
      end
    end
    if( ( rn != null ) && ( rn.kind == MON_STALL ) ) begin
      if( fl != null ) n_flush_blocked++;
      else             n_stalls++;
    end

    if( model.inflight.size() > max_inflight ) max_inflight = model.inflight.size();

    // Flush last: the architectural map already includes this cycle's commit.
    r = null;
    if( fl != null ) begin
      n_flushes++;
      r         = new();
      r.kind    = MON_FLUSH;
      r.cycle   = fl.cycle;
      r.cause   = fl.cause;
      r.younger = model.apply_recover();
      r.free_before = free_before;
      if( cmt != null ) begin
        r.wen   = cmt.wen;
        r.waddr = cmt.waddr;
      end
      after_flush = 1;
    end

    // Event log for directed tests
    if( cmpl != null ) log.push_back( to_record( cmpl, free_before ) );
    if( cmt  != null ) log.push_back( to_record( cmt,  free_before ) );
    if( rn   != null ) log.push_back( to_record( rn,   free_before ) );
    if( r    != null ) log.push_back( r );
  endfunction

  function sb_record to_record( rename_mon_txn t, int unsigned free_before );
    sb_record r = new();
    r.kind  = t.kind;
    r.cycle = t.cycle;
    r.areg  = t.areg;
    r.preg  = t.preg;
    r.ppreg = t.ppreg;
    r.wen   = t.wen;
    r.waddr = t.waddr;
    r.free_before = free_before;
    for( int s = 0; s < 2; s++ ) begin
      r.src_areg[s]    = t.src_areg[s];
      r.src_preg[s]    = t.src_preg[s];
      r.src_pending[s] = t.src_pending[s];
    end
    return r;
  endfunction

  task run();
    rename_mon_txn t;
    forever begin
      mon2sb.get( t );
      if( t.kind == MON_CYCLE_END ) process_cycle();
      else                          cyc.push_back( t );
    end
  endtask

  // End of test: nothing may still be in flight and every spare register
  // must be back on the free list.
  function void final_check();
    check( model.inflight.size() == 0, -1,
      $sformatf( "end of test: %0d writers still in flight", model.inflight.size() ) );
    check( model.free_count() == model.max_free(), -1,
      $sformatf( "end of test: %0d registers free, expected %0d",
                 model.free_count(), model.max_free() ) );
  endfunction

endclass
