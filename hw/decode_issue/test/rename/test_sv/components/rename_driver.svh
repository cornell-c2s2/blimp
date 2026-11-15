//========================================================================
// rename_driver.svh
//========================================================================
// Drives RenameTable the way BLIMP's pipeline would, so every commit and
// flush it produces is legal:
//
//   rename    Present the next instruction (alloc + two lookups). If
//             alloc_rdy is low the same instruction is retried next cycle
//             (a stall), exactly like decode holding its F register.
//   complete  Each cycle, write back one renamed instruction whose
//             complete_delay has elapsed. Completion can be out of order.
//   commit    Retire the oldest instruction once it has completed (in
//             order, like the ROB head). The commit carries the preg and
//             ppreg the DUT returned when that instruction was renamed.
//   flush     An instruction with a flush cause asserts recover in the
//             same cycle it commits (BLIMP squashes at commit). Every
//             younger in-flight instruction, and the one being presented
//             to rename that cycle, is discarded.
//
// The small "ROB" here is only stimulus bookkeeping. The scoreboard never
// sees it; it checks the DUT from the monitor's observations alone.
//
// Timing: inputs are driven on the falling edge; the result of the cycle
// is read through mon_cb (sampled just before the rising edge).

class rename_driver;

  typedef struct {
    rename_item  it;
    bit    [5:0] preg;
    bit    [5:0] ppreg;
    int unsigned age;        // cycles since rename
    bit          completed;
  } rob_entry_t;

  virtual rename_if      vif;
  mailbox #(rename_item) gen2drv;

  // Knob: chance (percent) that a ready head is not committed this cycle.
  // Backpressure lets the free list drain and builds deeper in-flight
  // windows.
  int unsigned commit_stall_pct = 0;

  rob_entry_t  rob [$];
  rename_item  cur;            // instruction currently presented to rename
  bit          hold_commits = 0;
  int unsigned hold_left    = 0;  // >0: hold releases itself after this many cycles
  int unsigned idle_left    = 0;
  bit          draining     = 0;

  // Statistics (the env compares these with the scoreboard at the end).
  int unsigned instrs_fetched = 0;
  int unsigned renamed        = 0;
  int unsigned committed      = 0;
  int unsigned flushed        = 0;  // discarded younger + squashed at rename
  int unsigned stall_cycles   = 0;
  int unsigned flushes        = 0;

  // What this cycle drove (needed after the edge).
  bit presented, committing, flushing;

  function new( virtual rename_if vif, mailbox #(rename_item) gen2drv );
    this.vif     = vif;
    this.gen2drv = gen2drv;
  endfunction

  function void idle_pins();
    vif.alloc_en       = 0;
    vif.alloc_areg     = 0;
    vif.lookup_en[0]   = 0;
    vif.lookup_en[1]   = 0;
    vif.lookup_areg[0] = 0;
    vif.lookup_areg[1] = 0;
    vif.complete_val   = 0;
    vif.complete_preg  = 0;
    vif.commit_val     = 0;
    vif.commit_wen     = 0;
    vif.commit_waddr   = 0;
    vif.commit_preg    = 0;
    vif.commit_ppreg   = 0;
    vif.recover        = 0;
    vif.recover_cause  = 0;
  endfunction

  // True once every instruction the generator produced has either
  // committed or been flushed, and nothing is left in flight.
  function bit idle_now();
    return ( gen2drv.num() == 0 ) && ( cur == null ) && ( rob.size() == 0 )
        && ( idle_left == 0 );
  endfunction

  function int unsigned retired();
    return committed + flushed;
  endfunction

  //----------------------------------------------------------------------
  // Fetch: take control items until an instruction is ready to present
  //----------------------------------------------------------------------

  function void fetch();
    rename_item it;
    if( draining ) begin
      if( rob.size() != 0 ) return;
      draining = 0;
    end
    while( ( cur == null ) && ( idle_left == 0 ) && !draining ) begin
      if( !gen2drv.try_get( it ) ) return;
      case( it.kind )
        ITEM_INSTR:           begin cur = it; instrs_fetched++; end
        ITEM_HOLD_COMMITS:    begin hold_commits = 1; hold_left = it.idle_cycles; end
        ITEM_RELEASE_COMMITS: hold_commits = 0;
        ITEM_IDLE:            idle_left = it.idle_cycles;
        ITEM_DRAIN:           draining = ( rob.size() != 0 );
      endcase
    end
  endfunction

  //----------------------------------------------------------------------
  // One cycle of stimulus (falling edge)
  //----------------------------------------------------------------------

  function void drive_cycle();
    int unsigned cands [$];
    idle_pins();
    presented  = 0;
    committing = 0;
    flushing   = 0;

    fetch();

    // A timed hold releases itself (lets a test hold commits while an
    // instruction is stalled in rename, which would block a RELEASE item).
    if( hold_commits && ( hold_left > 0 ) ) begin
      hold_left--;
      if( hold_left == 0 ) hold_commits = 0;
    end

    // Commit the oldest instruction if it finished in an earlier cycle.
    if( !hold_commits && ( rob.size() > 0 ) && rob[0].completed
        && ( $urandom_range( 99 ) >= commit_stall_pct ) ) begin
      committing       = 1;
      vif.commit_val   = 1;
      vif.commit_wen   = ( rob[0].it.rd != 0 );
      vif.commit_waddr = rob[0].it.rd;
      vif.commit_preg  = rob[0].preg;
      vif.commit_ppreg = rob[0].ppreg;
      if( rob[0].it.cause != CAUSE_NONE ) begin
        flushing          = 1;
        vif.recover       = 1;
        vif.recover_cause = rob[0].it.cause;
      end
    end

    // Write back one instruction whose latency has elapsed (any order).
    // Instructions without a destination complete without using the port.
    foreach( rob[i] ) begin
      if( rob[i].completed || ( rob[i].age < rob[i].it.complete_delay ) ) continue;
      if( rob[i].it.rd == 0 ) rob[i].completed = 1;
      else                    cands.push_back( i );
    end
    if( cands.size() > 0 ) begin
      int unsigned pick = cands[ $urandom_range( cands.size() - 1 ) ];
      vif.complete_val  = 1;
      vif.complete_preg = rob[pick].preg;
      rob[pick].completed = 1;   // visible to commit from next cycle on
    end

    // Present the next instruction to rename, unless idling.
    if( idle_left > 0 ) begin
      idle_left--;
    end else if( cur != null ) begin
      presented          = 1;
      vif.alloc_en       = 1;
      vif.alloc_areg     = cur.rd;
      vif.lookup_en[0]   = 1;
      vif.lookup_en[1]   = 1;
      vif.lookup_areg[0] = cur.rs1;
      vif.lookup_areg[1] = cur.rs2;
    end
  endfunction

  //----------------------------------------------------------------------
  // Bookkeeping after the edge
  //----------------------------------------------------------------------

  function void after_edge();
    foreach( rob[i] ) rob[i].age++;

    if( committing ) begin
      void'( rob.pop_front() );
      committed++;
    end

    if( flushing ) begin
      // Everything younger than the flushing instruction is wrong path.
      flushes++;
      flushed += rob.size();
      rob.delete();
      if( presented ) begin
        flushed++;        // squashed in decode, never renamed
        cur = null;
      end
      return;
    end

    if( presented ) begin
      if( vif.mon_cb.alloc_rdy ) begin
        rob_entry_t e;
        e.it        = cur;
        e.preg      = vif.mon_cb.alloc_preg;
        e.ppreg     = vif.mon_cb.alloc_ppreg;
        e.age       = 0;
        e.completed = 0;
        rob.push_back( e );
        renamed++;
        cur = null;
      end else begin
        stall_cycles++;   // retry the same instruction next cycle
      end
    end
  endfunction

  task run();
    idle_pins();
    forever begin
      @( negedge vif.clk );
      if( vif.rst ) begin
        idle_pins();
        continue;
      end
      drive_cycle();
      @( vif.mon_cb );
      after_edge();
    end
  endtask

endclass
