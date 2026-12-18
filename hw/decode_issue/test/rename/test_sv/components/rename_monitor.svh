//========================================================================
// rename_monitor.svh
//========================================================================
// Passive. Every cycle (just before the rising edge) it reads the pins and
// state probes and publishes, in this order:
//
//   MON_STATE      pre-update snapshot (free list, both maps, pending bits)
//   MON_COMPLETE   if a writeback happened
//   MON_COMMIT     if an instruction committed
//   MON_FLUSH      if recover was asserted
//   MON_RENAME     if a rename was accepted   } at most one
//   MON_STALL      if a rename was refused    }
//   MON_CYCLE_END
//
// The same handles go to the scoreboard and to coverage. Nothing here
// knows about the stimulus; a full-core monitor that publishes the same
// transactions can reuse the scoreboard and coverage unchanged.

class rename_monitor;

  virtual rename_if         vif;
  mailbox #(rename_mon_txn) mon2sb;
  mailbox #(rename_mon_txn) mon2cov;
  longint                   cycle = 0;

  function new( virtual rename_if vif, mailbox #(rename_mon_txn) mon2sb,
                mailbox #(rename_mon_txn) mon2cov );
    this.vif     = vif;
    this.mon2sb  = mon2sb;
    this.mon2cov = mon2cov;
  endfunction

  function void publish( rename_mon_txn t );
    void'( mon2sb.try_put( t ) );
    void'( mon2cov.try_put( t ) );
  endfunction

  function void sample();
    rename_mon_txn t;

    t = new( MON_STATE, cycle );
    t.free_vec = vif.mon_cb.free_vec;
    for( int a = 0; a < 32; a++ ) begin
      t.rt_preg[a]    = vif.mon_cb.rt_preg[a];
      t.rt_pending[a] = vif.mon_cb.rt_pending[a];
      t.art_preg[a]   = vif.mon_cb.art_preg[a];
    end
    publish( t );

    if( vif.mon_cb.complete_val ) begin
      t = new( MON_COMPLETE, cycle );
      t.preg = vif.mon_cb.complete_preg;
      publish( t );
    end

    if( vif.mon_cb.commit_val ) begin
      t = new( MON_COMMIT, cycle );
      t.wen   = vif.mon_cb.commit_wen;
      t.waddr = vif.mon_cb.commit_waddr;
      t.preg  = vif.mon_cb.commit_preg;
      t.ppreg = vif.mon_cb.commit_ppreg;
      publish( t );
    end

    if( vif.mon_cb.recover ) begin
      t = new( MON_FLUSH, cycle );
      t.cause = flush_cause_e'( vif.mon_cb.recover_cause );
      publish( t );
    end

    if( vif.mon_cb.alloc_en ) begin
      t = new( vif.mon_cb.alloc_rdy ? MON_RENAME : MON_STALL, cycle );
      t.areg  = vif.mon_cb.alloc_areg;
      t.preg  = vif.mon_cb.alloc_preg;
      t.ppreg = vif.mon_cb.alloc_ppreg;
      for( int s = 0; s < 2; s++ ) begin
        t.src_valid[s]   = vif.mon_cb.lookup_en[s];
        t.src_areg[s]    = vif.mon_cb.lookup_areg[s];
        t.src_preg[s]    = vif.mon_cb.lookup_preg[s];
        t.src_pending[s] = vif.mon_cb.lookup_pending[s];
      end
      publish( t );
    end

    t = new( MON_CYCLE_END, cycle );
    publish( t );
  endfunction

  task run();
    forever begin
      @( vif.mon_cb );
      // Skip reset cycles, and also X/Z (before anything drives reset).
      if( vif.mon_cb.rst !== 1'b0 ) continue;
      sample();
      cycle++;
    end
  endtask

endclass
