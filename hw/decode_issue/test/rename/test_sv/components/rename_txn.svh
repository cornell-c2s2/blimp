//========================================================================
// rename_txn.svh
//========================================================================
// Two transaction types:
//
//   rename_item     Stimulus, generator -> driver. Either one instruction
//                   (dest, two sources, how long until it completes, and
//                   whether it flushes when it commits) or a control item
//                   that steers the driver (hold commits, idle, drain).
//
//   rename_mon_txn  Observation, monitor -> scoreboard and coverage. One
//                   event the monitor saw on the pins in one cycle. These
//                   carry no stimulus-side information, so the scoreboard
//                   and coverage work the same whatever produced the
//                   traffic (this unit bench, or full BLIMP running a
//                   generated program).

typedef enum int {
  ITEM_INSTR,          // one instruction to rename
  ITEM_HOLD_COMMITS,   // driver stops committing until released (or for
                       // idle_cycles cycles if idle_cycles > 0)
  ITEM_RELEASE_COMMITS,
  ITEM_IDLE,           // driver presents no rename for idle_cycles cycles
  ITEM_DRAIN           // driver waits until nothing is in flight
} item_kind_e;

// What happens when the instruction commits.
typedef enum int {
  CAUSE_NONE   = 0,    // ordinary instruction, no flush
  CAUSE_BRANCH = 1,    // taken branch or jump: flush younger instructions
  CAUSE_ECALL  = 2     // trap: flush younger instructions, writes nothing
} flush_cause_e;

//------------------------------------------------------------------------
// rename_item
//------------------------------------------------------------------------

class rename_item;

  static int unsigned next_id = 0;
  int unsigned id;

  rand item_kind_e   kind;
  rand bit     [4:0] rd;       // 0 means no destination (x0)
  rand bit     [4:0] rs1;
  rand bit     [4:0] rs2;
  rand flush_cause_e cause;
  rand int unsigned  complete_delay; // cycles after rename before writeback
  int unsigned       idle_cycles = 0;

  // Random-stream knobs, set by the generator before randomize().
  int unsigned pool_size     = 4;   // destinations/sources from x1..x<pool>
  int unsigned x0_pct        = 5;
  int unsigned branch_pct    = 0;   // taken branch (rd = 0)
  int unsigned jal_pct       = 0;   // jump that also writes rd
  int unsigned ecall_pct     = 0;
  int unsigned max_delay     = 6;

  constraint c_kind { kind == ITEM_INSTR; }

  // Heavy reuse: registers come from a small pool so the same architectural
  // register has several writers in flight and readers hit pending values.
  constraint c_regs {
    rd  dist { 0 := x0_pct, [1:pool_size] :/ (100 - x0_pct) };
    rs1 dist { 0 := x0_pct, [1:pool_size] :/ (100 - x0_pct) };
    rs2 dist { 0 := x0_pct, [1:pool_size] :/ (100 - x0_pct) };
  }

  // link = jump-and-link (jal/jalr): flushes like a branch but also writes
  // rd, so its own write commits in the same cycle as the flush.
  rand bit link;

  constraint c_cause {
    cause dist {
      CAUSE_NONE   := 100 - branch_pct - jal_pct - ecall_pct,
      CAUSE_BRANCH := branch_pct + jal_pct,
      CAUSE_ECALL  := ecall_pct
    };
    link dist { 1 := jal_pct, 0 := 100 - jal_pct };
    link -> ( cause == CAUSE_BRANCH );
    // An ecall writes no register; neither does a plain taken branch.
    ( cause == CAUSE_ECALL )             -> rd == 0;
    ( cause == CAUSE_BRANCH && !link )   -> rd == 0;
  }

  constraint c_delay { complete_delay inside {[0:max_delay]}; }

  function new();
    id = next_id++;
  endfunction

  function string convert2string();
    case( kind )
      ITEM_INSTR:
        return $sformatf( "#%0d instr rd=x%0d rs1=x%0d rs2=x%0d cause=%s delay=%0d",
                          id, rd, rs1, rs2, cause.name(), complete_delay );
      ITEM_IDLE:
        return $sformatf( "#%0d idle %0d", id, idle_cycles );
      default:
        return $sformatf( "#%0d %s", id, kind.name() );
    endcase
  endfunction

endclass

//------------------------------------------------------------------------
// rename_mon_txn
//------------------------------------------------------------------------

typedef enum int {
  MON_STATE,     // pre-update state snapshot; first txn of every cycle
  MON_COMPLETE,  // writeback of one physical register
  MON_COMMIT,    // in-order commit (frees ppreg if it wrote a register)
  MON_FLUSH,     // recover asserted
  MON_RENAME,    // rename accepted (alloc_en and alloc_rdy)
  MON_STALL,     // rename presented but not accepted (alloc_rdy low)
  MON_CYCLE_END  // marks the end of one cycle's events
} mon_kind_e;

class rename_mon_txn;

  mon_kind_e   kind;
  longint      cycle;

  // MON_RENAME / MON_STALL
  bit    [4:0] areg;
  bit    [5:0] preg;
  bit    [5:0] ppreg;
  bit          src_valid   [2];
  bit    [4:0] src_areg    [2];
  bit    [5:0] src_preg    [2];
  bit          src_pending [2];

  // MON_COMPLETE uses preg. MON_COMMIT uses wen, waddr, preg, ppreg.
  bit          wen;
  bit    [4:0] waddr;

  // MON_FLUSH
  flush_cause_e cause;

  // MON_STATE
  bit   [63:0] free_vec;
  bit    [5:0] rt_preg    [32];
  bit          rt_pending [32];
  bit    [5:0] art_preg   [32];

  function new( mon_kind_e kind, longint cycle );
    this.kind  = kind;
    this.cycle = cycle;
  endfunction

  function string convert2string();
    case( kind )
      MON_RENAME:
        return $sformatf( "c%0d RENAME x%0d -> P%0d (prev P%0d) src x%0d:P%0d%s x%0d:P%0d%s",
          cycle, areg, preg, ppreg,
          src_areg[0], src_preg[0], src_pending[0] ? "*" : "",
          src_areg[1], src_preg[1], src_pending[1] ? "*" : "" );
      MON_STALL:    return $sformatf( "c%0d STALL x%0d", cycle, areg );
      MON_COMPLETE: return $sformatf( "c%0d COMPLETE P%0d", cycle, preg );
      MON_COMMIT:
        return $sformatf( "c%0d COMMIT wen=%0b x%0d P%0d (prev P%0d)",
                          cycle, wen, waddr, preg, ppreg );
      MON_FLUSH:    return $sformatf( "c%0d FLUSH %s", cycle, cause.name() );
      MON_STATE:    return $sformatf( "c%0d STATE free=%h", cycle, free_vec );
      default:      return $sformatf( "c%0d %s", cycle, kind.name() );
    endcase
  endfunction

endclass
