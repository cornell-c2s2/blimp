//========================================================================
// rename_coverage.svh
//========================================================================
// Functional coverage sampled from monitor transactions only. The little
// state kept here (writers in flight per register, last renamed dest) is
// rebuilt from observations, so this class works for any stimulus source.
//
// Covergroups:
//   cg_free    free-list occupancy each cycle, and stalls by occupancy
//   cg_rename  x0 as dest/source, back-to-back same dest, every
//              architectural register used as a destination
//   cg_raw     RAW with 0/1/2+ pending writers, same-cycle writeback bypass
//   cg_flush   flush cause x younger writers in flight, jump-and-link
//              flush (commit writes rd in the flush cycle), rename blocked
//              by the flush, free-list occupancy at the flush

class rename_coverage;

  mailbox #(rename_mon_txn) mon2cov;
  int unsigned              max_free;

  // Observation-derived tracking
  int unsigned writers [32];
  int unsigned inflight_total = 0;
  bit [4:0]    last_dest;
  bit          last_dest_valid = 0;
  rename_mon_txn cyc [$];

  // Sample variables
  int unsigned  cv_free;
  bit           cv_stall;
  bit           cv_dest_x0;
  bit           cv_src_x0;
  bit           cv_b2b_same_dest;
  bit     [4:0] cv_dest_reg;
  int unsigned  cv_raw_writers;
  bit           cv_bypass;
  flush_cause_e cv_cause;
  int unsigned  cv_younger;
  bit           cv_link;
  bit           cv_rename_blocked;

  covergroup cg_free( int unsigned max_free );
    option.per_instance = 1;
    cp_free: coverpoint cv_free {
      bins empty        = { 0 };
      bins nearly_empty = { 1 };
      bins mid          = { [2:( max_free > 2 ? max_free - 1 : 2 )] };
      bins full         = { max_free };
    }
    cp_stall: coverpoint cv_stall { bins no = { 0 }; bins yes = { 1 }; }
    // A stall can only happen with an empty free list. The scoreboard
    // flags any other stall as an error, so the impossible combinations
    // are excluded here rather than left as permanent holes.
    x_stall_free: cross cp_free, cp_stall {
      ignore_bins stall_not_empty = binsof( cp_stall.yes ) && !binsof( cp_free.empty );
    }
  endgroup

  covergroup cg_rename;
    option.per_instance = 1;
    cp_dest_x0:  coverpoint cv_dest_x0       { bins no = { 0 }; bins yes = { 1 }; }
    cp_src_x0:   coverpoint cv_src_x0        { bins no = { 0 }; bins yes = { 1 }; }
    cp_b2b:      coverpoint cv_b2b_same_dest { bins no = { 0 }; bins yes = { 1 }; }
    // Every architectural register renamed at least once. The table is a
    // separate piece of logic per register, so a register no test writes
    // is untested logic.
    cp_dest_reg: coverpoint cv_dest_reg iff ( !cv_dest_x0 ) { bins x[] = { [1:31] }; }
  endgroup

  // Sampled once per source lookup of a non-x0 register.
  covergroup cg_raw;
    option.per_instance = 1;
    cp_writers: coverpoint cv_raw_writers {
      bins none     = { 0 };
      bins one      = { 1 };
      bins multiple = { [2:$] };
    }
    cp_bypass: coverpoint cv_bypass { bins no = { 0 }; bins yes = { 1 }; }
  endgroup

  covergroup cg_flush( int unsigned max_free );
    option.per_instance = 1;
    cp_cause: coverpoint cv_cause {
      bins branch = { CAUSE_BRANCH };
      bins ecall  = { CAUSE_ECALL };
    }
    cp_younger: coverpoint cv_younger {
      bins zero = { 0 };
      bins one  = { 1 };
      bins few  = { [2:3] };
      bins many = { [4:$] };
    }
    cp_link:    coverpoint cv_link           { bins no = { 0 }; bins yes = { 1 }; }
    cp_blocked: coverpoint cv_rename_blocked { bins no = { 0 }; bins yes = { 1 }; }
    cp_free_at_flush: coverpoint cv_free {
      bins empty = { 0 };
      bins some  = { [1:$] };
    }
    x_cause_younger: cross cp_cause, cp_younger;
  endgroup

  function new( mailbox #(rename_mon_txn) mon2cov, int unsigned num_pregs );
    this.mon2cov  = mon2cov;
    this.max_free = num_pregs - 32;
    cg_free   = new( max_free );
    cg_rename = new();
    cg_raw    = new();
    cg_flush  = new( max_free );
  endfunction

  function void reset();
    foreach( writers[a] ) writers[a] = 0;
    inflight_total  = 0;
    last_dest_valid = 0;
    cyc.delete();
  endfunction

  function void process_cycle();
    rename_mon_txn st, cmpl, cmt, fl, rn;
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

    // Free-list occupancy at the start of the cycle
    cv_free = 0;
    if( st != null ) for( int p = 1; p < 64; p++ ) cv_free += st.free_vec[p];
    // Free-list stalls only; a rename refused because of a flush is
    // covered by cg_flush.cp_blocked.
    cv_stall = ( rn != null ) && ( rn.kind == MON_STALL ) && ( fl == null );
    cg_free.sample();

    // Renames and source lookups (writer counts are pre-cycle state)
    if( rn != null ) begin
      for( int s = 0; s < 2; s++ ) begin
        if( !rn.src_valid[s] || ( rn.src_areg[s] == 0 ) ) continue;
        cv_raw_writers = writers[rn.src_areg[s]];
        cv_bypass      = ( cmpl != null ) && ( cmpl.preg == rn.src_preg[s] )
                         && ( writers[rn.src_areg[s]] > 0 );
        cg_raw.sample();
      end
      if( rn.kind == MON_RENAME ) begin
        cv_dest_x0       = ( rn.areg == 0 );
        cv_dest_reg      = rn.areg;
        cv_src_x0        = ( rn.src_valid[0] && ( rn.src_areg[0] == 0 ) )
                        || ( rn.src_valid[1] && ( rn.src_areg[1] == 0 ) );
        cv_b2b_same_dest = last_dest_valid && ( rn.areg != 0 ) && ( rn.areg == last_dest );
        cg_rename.sample();
      end
    end

    // Update tracking in RTL order: commit, rename, flush
    if( ( cmt != null ) && cmt.wen && ( cmt.waddr != 0 ) ) begin
      if( writers[cmt.waddr] > 0 ) writers[cmt.waddr]--;
      if( inflight_total > 0 )     inflight_total--;
    end
    if( ( rn != null ) && ( rn.kind == MON_RENAME ) ) begin
      if( rn.areg != 0 ) begin
        writers[rn.areg]++;
        inflight_total++;
      end
      last_dest       = rn.areg;
      last_dest_valid = 1;
    end
    if( fl != null ) begin
      cv_cause          = fl.cause;
      cv_younger        = inflight_total;
      cv_link           = ( cmt != null ) && cmt.wen && ( cmt.waddr != 0 );
      cv_rename_blocked = ( rn != null );
      cg_flush.sample();
      foreach( writers[a] ) writers[a] = 0;
      inflight_total  = 0;
      last_dest_valid = 0;
    end
  endfunction

  task run();
    rename_mon_txn t;
    forever begin
      mon2cov.get( t );
      if( t.kind == MON_CYCLE_END ) process_cycle();
      else                          cyc.push_back( t );
    end
  endtask

  function void report();
    $display( "  coverage: free %0.1f%%  rename %0.1f%%  raw %0.1f%%  flush %0.1f%%",
              cg_free.get_inst_coverage(), cg_rename.get_inst_coverage(),
              cg_raw.get_inst_coverage(), cg_flush.get_inst_coverage() );
  endfunction

endclass
