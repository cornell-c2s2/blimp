//========================================================================
// rename_model.svh
//========================================================================
// Untimed reference model of the rename stage:
//
//   spec_map[a]   speculative map (what decode sees): areg -> preg
//   art[a]        architectural map (committed state):  areg -> preg
//   free[p]       free list (1 = free). P0 is x0 and never free.
//   pending[p]    value of p not yet written back
//   inflight      renamed, uncommitted instructions that write a register,
//                 oldest first
//
// The model never looks at pins and never checks anything itself. The
// scoreboard asks it what should happen (expect_* / query functions),
// compares, and then calls apply_* in the same order the RTL updates state
// within one cycle: complete, commit, rename, recover. Because it only
// consumes observed events, it works unchanged inside a full-core
// environment where the events come from BLIMP running a program.

class rename_model;

  typedef struct {
    bit [4:0] areg;
    bit [5:0] preg;
    bit [5:0] ppreg;
    bit       completed;
  } inflight_t;

  int unsigned num_pregs;

  bit [5:0]    spec_map [32];
  bit [5:0]    art      [32];
  bit          free     [64];
  bit          pending  [64];
  inflight_t   inflight [$];

  function new( int unsigned num_pregs );
    this.num_pregs = num_pregs;
    reset();
  endfunction

  // Reset state of RenameTable: xi -> Pi in both maps, P32..P(N-1) free.
  function void reset();
    for( int a = 0; a < 32; a++ ) begin
      spec_map[a] = a;
      art[a]      = a;
    end
    for( int p = 0; p < 64; p++ ) begin
      free[p]    = ( p >= 32 ) && ( p < num_pregs );
      pending[p] = 0;
    end
    inflight.delete();
  endfunction

  //----------------------------------------------------------------------
  // Queries
  //----------------------------------------------------------------------

  function int unsigned free_count();
    free_count = 0;
    for( int p = 1; p < num_pregs; p++ ) free_count += free[p];
  endfunction

  // Most free registers there can be: everything except the 31 committed
  // mappings. Reached whenever nothing is in flight.
  function int unsigned max_free();
    return num_pregs - 32;
  endfunction

  function int lowest_free();
    for( int p = 1; p < num_pregs; p++ ) if( free[p] ) return p;
    return -1;
  endfunction

  // Number of in-flight writers of areg (used for RAW coverage and tests).
  function int unsigned writers_in_flight( bit [4:0] areg );
    writers_in_flight = 0;
    foreach( inflight[i] ) if( inflight[i].areg == areg ) writers_in_flight++;
  endfunction

  function int find_inflight_preg( bit [5:0] preg );
    foreach( inflight[i] ) if( inflight[i].preg == preg ) return i;
    return -1;
  endfunction

  //----------------------------------------------------------------------
  // Expected outputs for this cycle (computed from the pre-update state)
  //----------------------------------------------------------------------

  // A rename can be accepted unless the free list is empty. x0 never needs
  // a register. (The scoreboard also expects a stall while recovering.)
  function bit expect_rdy( bit [4:0] areg );
    return ( areg == 0 ) || ( free_count() > 0 );
  endfunction

  // Source lookup. A writeback in the same cycle as the lookup is bypassed:
  // the source is reported ready even though the table updates next edge.
  function void expect_lookup( input  bit [4:0] areg,
                               input  bit       complete_val,
                               input  bit [5:0] complete_preg,
                               output bit [5:0] preg,
                               output bit       pend );
    if( areg == 0 ) begin
      preg = 0;
      pend = 0;
      return;
    end
    preg = spec_map[areg];
    pend = pending[preg] && !( complete_val && ( complete_preg == preg ) );
  endfunction

  //----------------------------------------------------------------------
  // State updates, in RTL order
  //----------------------------------------------------------------------

  function void apply_complete( bit [5:0] preg );
    int i;
    pending[preg] = 0;
    i = find_inflight_preg( preg );
    if( i >= 0 ) inflight[i].completed = 1;
  endfunction

  // Only commits that write a real register touch rename state: the old
  // mapping (ppreg) goes back on the free list and the architectural map
  // takes the new one. The scoreboard has already checked that the commit
  // matches the oldest in-flight writer.
  function void apply_commit( bit wen, bit [4:0] waddr, bit [5:0] preg,
                              bit [5:0] ppreg );
    if( !wen || ( waddr == 0 ) ) return;
    free[ppreg] = 1;
    art[waddr]  = preg;
    if( inflight.size() > 0 ) void'( inflight.pop_front() );
  endfunction

  function void apply_rename( bit [4:0] areg, bit [5:0] preg );
    inflight_t e;
    if( areg == 0 ) return;
    e.areg      = areg;
    e.preg      = preg;
    e.ppreg     = spec_map[areg];
    e.completed = 0;
    inflight.push_back( e );
    spec_map[areg] = preg;
    free[preg]     = 0;
    pending[preg]  = 1;
  endfunction

  // Flush: everything in flight is discarded, the speculative map becomes
  // the architectural map (which already includes this cycle's commit),
  // and every register the architectural map does not use is free.
  // Returns how many in-flight writers were discarded.
  function int unsigned apply_recover();
    bit used [64];
    apply_recover = inflight.size();
    inflight.delete();
    for( int a = 1; a < 32; a++ ) begin
      spec_map[a]      = art[a];
      used[art[a]]     = 1;
      pending[art[a]]  = 0;
    end
    for( int p = 1; p < num_pregs; p++ ) free[p] = !used[p];
  endfunction

endclass
