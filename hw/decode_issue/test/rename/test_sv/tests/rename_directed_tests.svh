//========================================================================
// rename_directed_tests.svh
//========================================================================
// Directed tests. Each one builds a short, exact scenario. The scoreboard
// checks every cycle as usual; check_scenario() then reads the event log
// to prove the scenario really happened and that the specific outcome
// the test is about is correct.
//
// All tests size themselves from S = number of spare registers
// (NUM_PREGS - 32), so they run on every suite (S = 1, 4 or 32).
//
// Register names below: Px is physical register x. At reset xi -> Pi and
// P32..P(31+S) are free.

//------------------------------------------------------------------------
// test_back_to_back_same_dest
//------------------------------------------------------------------------
// What: two writes to x5 in a row (A: add x5,x6,x6 then B: add x5,x6,x6),
//   with commits held at first, then one reader of x5.
// Expected:
//   - A gets a new register (P32), B gets a different one; B's "previous
//     mapping" is A's register.
//   - When A commits it frees P5 (x5's old register), not its own.
//   - A's register is freed only when B commits, and nobody is given A's
//     register in between.
//   - The reader of x5 maps to B's register.
// Bug it catches: commit freeing the wrong register. If the RTL freed
//   commit.preg instead of commit.ppreg, A's commit would put A's own
//   register (still mapped by nothing but still B's ppreg) back on the
//   free list too early; a later rename could take it while B still
//   needs to free it, and B's commit would then double free. The checks
//   below and the scoreboard's double-free check both fire.

class test_back_to_back_same_dest extends rename_base_test;
  function new( rename_env env, int unsigned seed );
    super.new( env, seed );
    name = "test_back_to_back_same_dest";
  endfunction

  virtual function void build_stimulus();
    env.gen.add_ctrl( ITEM_HOLD_COMMITS, 12 );   // released after 12 cycles
    env.gen.add_instr( 5, 6, 6 );                // A
    env.gen.add_instr( 5, 6, 6 );                // B
    env.gen.add_instr( 0, 5, 0 );                // reader of x5 (no dest)
    env.gen.add_ctrl( ITEM_DRAIN );
  endfunction

  virtual function void check_scenario();
    sb_record rn[$], cm[$], rd[$];
    foreach( env.sb.log[i] ) begin
      sb_record r = env.sb.log[i];
      if( ( r.kind == MON_RENAME ) && ( r.areg == 5 ) ) rn.push_back( r );
      if( ( r.kind == MON_COMMIT ) && r.wen && ( r.waddr == 5 ) ) cm.push_back( r );
      if( ( r.kind == MON_RENAME ) && ( r.areg == 0 ) && ( r.src_areg[0] == 5 ) ) rd.push_back( r );
    end
    expect_true( ( rn.size() == 2 ) && ( cm.size() == 2 ) && ( rd.size() == 1 ),
                 "expected 2 renames and 2 commits of x5 and one reader" );
    if( ( rn.size() != 2 ) || ( cm.size() != 2 ) || ( rd.size() != 1 ) ) return;

    expect_true( rn[0].preg != rn[1].preg, "A and B got the same register" );
    expect_true( rn[0].ppreg == 5,          "A's previous mapping is not P5" );
    expect_true( rn[1].ppreg == rn[0].preg, "B's previous mapping is not A's register" );
    expect_true( cm[0].ppreg == 5,          "A's commit did not free P5" );
    expect_true( cm[1].ppreg == rn[0].preg, "B's commit did not free A's register" );
    expect_true( rd[0].src_preg[0] == rn[1].preg, "reader of x5 does not map to B" );

    // Nobody may be given A's register before B's commit frees it.
    foreach( env.sb.log[i] ) begin
      sb_record r = env.sb.log[i];
      if( ( r.kind == MON_RENAME ) && ( r.cycle > rn[0].cycle ) && ( r.cycle <= cm[1].cycle )
          && ( r.areg != 0 ) && ( r.preg == rn[0].preg ) )
        expect_true( 0, $sformatf( "A's register P%0d reallocated at cycle %0d before B committed",
                                   rn[0].preg, r.cycle ) );
    end
  endfunction
endclass

//------------------------------------------------------------------------
// test_raw_multi_writer
//------------------------------------------------------------------------
// What: W writers of x7 in flight at once (W = min(3, S)), commits held.
//   The older writers have a long writeback latency; the youngest has a
//   short one. Reader 1 reads x7 right away; reader 2 reads x7 after the
//   youngest writer has written back but while the older ones are still
//   pending.
// Expected:
//   - Both readers map to the YOUNGEST writer's register.
//   - Reader 1 sees it pending, reader 2 sees it ready, even though older
//     writers of x7 are still pending.
// Bug it catches: a lookup that returns the committed mapping (P7) or the
//   oldest pending writer, e.g. a table updated at commit instead of at
//   rename. Reader 1 would get P7 and use a stale value. Another: pending
//   tracked per architectural register instead of per physical register,
//   so reader 2 would wait for the older writers for no reason (or, worse,
//   read early when an older writer completes).

class test_raw_multi_writer extends rename_base_test;
  int unsigned w;

  function new( rename_env env, int unsigned seed );
    super.new( env, seed );
    name = "test_raw_multi_writer";
  endfunction

  virtual function void build_stimulus();
    int unsigned spare = env.num_pregs - 32;
    w = ( spare < 3 ) ? spare : 3;
    env.gen.add_ctrl( ITEM_HOLD_COMMITS, 90 );
    for( int i = 0; i < int'( w ); i++ )
      env.gen.add_instr( 7, 1, 2, CAUSE_NONE, ( i == w - 1 ) ? 20 : 60 );
    env.gen.add_instr( 0, 7, 7 );                 // reader 1
    env.gen.add_ctrl( ITEM_IDLE, 30 );            // youngest writer completes
    env.gen.add_instr( 0, 7, 0 );                 // reader 2
    env.gen.add_ctrl( ITEM_DRAIN );
  endfunction

  virtual function void check_scenario();
    sb_record wr[$], rd[$];
    foreach( env.sb.log[i] ) begin
      sb_record r = env.sb.log[i];
      if( ( r.kind == MON_RENAME ) && ( r.areg == 7 ) ) wr.push_back( r );
      if( ( r.kind == MON_RENAME ) && ( r.areg == 0 ) && ( r.src_areg[0] == 7 ) ) rd.push_back( r );
    end
    expect_true( ( wr.size() == w ) && ( rd.size() == 2 ),
                 $sformatf( "expected %0d writers and 2 readers of x7", w ) );
    if( ( wr.size() != w ) || ( rd.size() != 2 ) ) return;

    expect_true( rd[0].src_preg[0] == wr[w-1].preg, "reader 1 does not map to the youngest writer" );
    expect_true( rd[0].src_preg[1] == wr[w-1].preg, "reader 1 (second source) not the youngest writer" );
    expect_true( rd[0].src_pending[0],              "reader 1 should see x7 pending" );
    expect_true( rd[1].src_preg[0] == wr[w-1].preg, "reader 2 does not map to the youngest writer" );
    expect_true( !rd[1].src_pending[0],             "reader 2 should see x7 ready" );
  endfunction
endclass

//------------------------------------------------------------------------
// test_x0
//------------------------------------------------------------------------
// What: commits held; S writers use up every free register. Then several
//   instructions with x0 as destination and as sources are renamed while
//   the free list is empty. Then a normal writer that reads x0.
// Expected:
//   - x0-destination instructions are accepted immediately even with an
//     empty free list, get P0, and change nothing (no register taken).
//   - Lookups of x0 return P0, never pending (x0 always reads 0).
//   - The final writer stalls until a commit frees a register.
// Bug it catches: alloc_rdy depending on the free list for x0 too. The x0
//   instruction would stall forever behind held commits (here the
//   scoreboard reports "alloc_rdy 0, expected 1"). Another: renaming x0
//   like any register, which takes a free register per x0 write (a nop is
//   addi x0,x0,0) and leaks it: the conservation check fires.

class test_x0 extends rename_base_test;
  function new( rename_env env, int unsigned seed );
    super.new( env, seed );
    name = "test_x0";
  endfunction

  virtual function void build_stimulus();
    int unsigned spare = env.num_pregs - 32;
    // Hold long enough to use up every spare register first (one rename
    // per cycle), then keep the free list empty for a while.
    env.gen.add_ctrl( ITEM_HOLD_COMMITS, spare + 30 );
    for( int i = 0; i < int'( spare ); i++ ) env.gen.add_instr( 9, 1, 1 );
    env.gen.add_instr( 0, 0, 0 );   // nop: addi x0, x0, 0
    env.gen.add_instr( 0, 0, 9 );
    env.gen.add_instr( 0, 9, 0 );
    env.gen.add_instr( 0, 0, 0 );
    env.gen.add_instr( 8, 0, 0 );   // real writer reading x0: must wait
    env.gen.add_ctrl( ITEM_DRAIN );
  endfunction

  virtual function void check_scenario();
    int unsigned x0_renames = 0, x0_when_empty = 0, x0_lookups = 0;
    foreach( env.sb.log[i] ) begin
      sb_record r = env.sb.log[i];
      if( ( r.kind == MON_STALL ) && ( r.areg == 0 ) )
        expect_true( 0, $sformatf( "x0-destination instruction stalled at cycle %0d", r.cycle ) );
      if( ( r.kind == MON_RENAME ) && ( r.areg == 0 ) ) begin
        x0_renames++;
        if( r.free_before == 0 ) x0_when_empty++;
      end
      if( ( r.kind == MON_RENAME ) || ( r.kind == MON_STALL ) )
        for( int s = 0; s < 2; s++ )
          if( r.src_areg[s] == 0 ) begin
            x0_lookups++;
            expect_true( ( r.src_preg[s] == 0 ) && !r.src_pending[s],
                         $sformatf( "x0 lookup returned P%0d pending %0b", r.src_preg[s],
                                    r.src_pending[s] ) );
          end
    end
    expect_true( x0_renames == 4, $sformatf( "expected 4 x0 renames, saw %0d", x0_renames ) );
    expect_true( x0_when_empty > 0, "no x0 instruction was renamed while the free list was empty" );
    expect_true( x0_lookups > 0, "no x0 source lookups observed" );
    expect_true( count( MON_STALL, 8 ) > 0, "writer of x8 should have stalled on the empty free list" );
  endfunction
endclass

//------------------------------------------------------------------------
// test_free_list_empty
//------------------------------------------------------------------------
// What: commits held for S + 30 cycles while S + 3 writers (to different
//   registers) arrive. The first S take every spare register; the next
//   one stalls until commits resume and free registers.
// Expected:
//   - Stalls happen, and only while the free list is empty.
//   - While stalled nothing is allocated (no register handed out twice,
//     no P0).
//   - After commits resume, every writer is renamed exactly once; none is
//     lost or duplicated (the env compares driver and monitor counts).
//   - A register freed by a commit is not handed out in that same cycle
//     (the free list is registered); the scoreboard expects the stall.
// Bug it catches: alloc_rdy not dropping when the free list is empty. The
//   priority encoder then outputs nothing and the rename gets P0, which
//   the scoreboard flags as "got P0, which is not free". Or the stalled
//   instruction is dropped instead of retried: the driver and monitor
//   rename counts disagree at the end.

class test_free_list_empty extends rename_base_test;
  function new( rename_env env, int unsigned seed );
    super.new( env, seed );
    name = "test_free_list_empty";
  endfunction

  virtual function void build_stimulus();
    int unsigned spare = env.num_pregs - 32;
    env.gen.add_ctrl( ITEM_HOLD_COMMITS, spare + 30 );
    for( int i = 0; i < int'( spare ) + 3; i++ )
      env.gen.add_instr( 10 + ( i % 4 ), 1, 2 );
    env.gen.add_ctrl( ITEM_DRAIN );
  endfunction

  virtual function void check_scenario();
    int unsigned spare = env.num_pregs - 32;
    int unsigned stalls = 0;
    foreach( env.sb.log[i] ) begin
      sb_record r = env.sb.log[i];
      if( r.kind != MON_STALL ) continue;
      stalls++;
      expect_true( r.free_before == 0,
        $sformatf( "stall at cycle %0d with %0d free registers", r.cycle, r.free_before ) );
    end
    expect_true( stalls >= 20, $sformatf( "expected a long stall while commits were held, saw %0d cycles",
                                          stalls ) );
    expect_true( env.sb.n_renames == spare + 3,
      $sformatf( "expected %0d renames, saw %0d", spare + 3, env.sb.n_renames ) );
  endfunction
endclass

//------------------------------------------------------------------------
// test_flush_recovery
//------------------------------------------------------------------------
// Six flushes, each after the previous one has drained:
//   a) taken branch with up to 3 younger writers in flight
//   b) ecall with up to 2 younger writers in flight
//   c) jal x1 (jump that writes x1) followed by a younger write of x1
//   d) taken branch with no younger writer at all
//   e) ecall with no younger writer
//   f) ecall with exactly one younger writer
// Expected after every flush:
//   - rename table == ArchitecturalRenameTable, nothing pending (the
//     scoreboard checks this on the cycle after each flush)
//   - every register the discarded writers held is back on the free list
//     (free list == everything the architectural map does not use)
//   - no source is left pending (in a) one discarded writer is still
//     waiting for writeback when the flush happens)
//   - for c), x1 maps to the jump's own register: the commit in the flush
//     cycle must be included in the recovered map
// Bug it catches: recovery that copies the architectural map as it was
//   BEFORE this cycle's commit. In c) x1 would be restored to P1, the
//   jump's register would be neither mapped nor free (leaked), and the
//   scoreboard reports both the map mismatch and a conservation error.
//   Another: recovery that does not rebuild the free list, so the
//   discarded writers' registers leak; after a few flushes the free list
//   is empty for good and the core hangs.

class test_flush_recovery extends rename_base_test;
  int unsigned exp_younger [6];
  int unsigned spare;

  function new( rename_env env, int unsigned seed );
    super.new( env, seed );
    name = "test_flush_recovery";
  endfunction

  function int unsigned min2( int unsigned a, int unsigned b );
    return ( a < b ) ? a : b;
  endfunction

  virtual function void build_stimulus();
    spare = env.num_pregs - 32;

    // a) branch, then up to 3 younger writers
    env.gen.add_instr( 0, 1, 2, CAUSE_BRANCH, 10 );
    env.gen.add_instr( 11, 1, 1 );
    env.gen.add_instr( 12, 11, 1 );
    // Long writeback latency: still pending when the flush hits, so the
    // recovered map must clear pending bits, not keep them.
    env.gen.add_instr( 13, 12, 11, CAUSE_NONE, 40 );
    env.gen.add_ctrl( ITEM_DRAIN );
    exp_younger[0] = min2( 3, spare );

    // b) ecall, then up to 2 younger writers
    env.gen.add_instr( 0, 0, 0, CAUSE_ECALL, 10 );
    env.gen.add_instr( 14, 1, 1 );
    env.gen.add_instr( 15, 14, 1 );
    env.gen.add_ctrl( ITEM_DRAIN );
    exp_younger[1] = min2( 2, spare );

    // c) jal x1 (takes a register itself), then a younger write of x1
    env.gen.add_instr( 1, 0, 0, CAUSE_BRANCH, 10 );
    env.gen.add_instr( 1, 1, 0 );
    env.gen.add_instr( 2, 1, 0 );
    env.gen.add_ctrl( ITEM_DRAIN );
    exp_younger[2] = min2( 2, spare - 1 );

    // d) branch with nothing younger (rename idles until it has flushed)
    env.gen.add_instr( 0, 1, 2, CAUSE_BRANCH, 0 );
    env.gen.add_ctrl( ITEM_IDLE, 10 );
    env.gen.add_ctrl( ITEM_DRAIN );
    exp_younger[3] = 0;

    // e) ecall with nothing younger
    env.gen.add_instr( 0, 0, 0, CAUSE_ECALL, 0 );
    env.gen.add_ctrl( ITEM_IDLE, 10 );
    env.gen.add_ctrl( ITEM_DRAIN );
    exp_younger[4] = 0;

    // f) ecall with exactly one younger writer
    env.gen.add_instr( 0, 0, 0, CAUSE_ECALL, 10 );
    env.gen.add_instr( 16, 1, 1 );
    env.gen.add_ctrl( ITEM_IDLE, 15 );
    env.gen.add_ctrl( ITEM_DRAIN );
    exp_younger[5] = 1;
  endfunction

  virtual function void check_scenario();
    sb_record fl[$];
    bit [5:0] jal_preg;
    bit       found_jal = 0;

    foreach( env.sb.log[i] ) begin
      sb_record r = env.sb.log[i];
      if( r.kind == MON_FLUSH ) fl.push_back( r );
      // The first rename of x1 in this test is the jal's own register.
      if( ( r.kind == MON_RENAME ) && ( r.areg == 1 ) && !found_jal ) begin
        jal_preg  = r.preg;
        found_jal = 1;
      end
    end
    expect_true( fl.size() == 6, $sformatf( "expected 6 flushes, saw %0d", fl.size() ) );
    if( fl.size() != 6 ) return;

    expect_true( fl[0].cause == CAUSE_BRANCH, "flush a) should be a branch" );
    expect_true( fl[1].cause == CAUSE_ECALL,  "flush b) should be an ecall" );
    expect_true( fl[2].cause == CAUSE_BRANCH, "flush c) should be a jump" );
    expect_true( fl[2].wen && ( fl[2].waddr == 1 ), "flush c) should commit a write of x1" );
    expect_true( fl[4].cause == CAUSE_ECALL,  "flush e) should be an ecall" );
    expect_true( fl[5].cause == CAUSE_ECALL,  "flush f) should be an ecall" );
    for( int i = 0; i < 6; i++ )
      expect_true( fl[i].younger == exp_younger[i],
        $sformatf( "flush %0d discarded %0d younger writers, expected %0d",
                   i, fl[i].younger, exp_younger[i] ) );

    // x1 is not written after the jump, so it must still map to the
    // jump's register.
    expect_true( found_jal && ( env.sb.model.art[1] == jal_preg ),
      $sformatf( "after jal x1 flush, x1 should map to the jump's register P%0d", jal_preg ) );
  endfunction
endclass

//------------------------------------------------------------------------
// test_all_registers
//------------------------------------------------------------------------
// What: writes every architectural register x1..x31 once, reads every one
//   back, then flushes while younger writes of x16..x31 are in flight and
//   reads every register again.
// Why: the rename table is one generated block of logic per architectural
//   register. The other tests only touch a dozen registers (the random
//   ones only x1..x4), so most of those blocks were never exercised. The
//   mutation check proved it: breaking only x20's entry went unnoticed
//   until this test existed.
// Expected:
//   - every register is renamed (see cg_rename.cp_dest_reg coverage)
//   - each reader (all issued with nothing in flight) maps to the last
//     committed write of its register, before and after the flush
//   - after the flush every entry is restored from the architectural map
//     (checked by the scoreboard the cycle after the flush)
// Bug it catches: a wiring error in one entry, e.g. entry 20 never
//   updating on rename. x20 would keep pointing at P20, the scoreboard
//   reports "rename table x20 -> P20, model P.." and the reader of x20
//   gets a stale register.

class test_all_registers extends rename_base_test;
  function new( rename_env env, int unsigned seed );
    super.new( env, seed );
    name = "test_all_registers";
  endfunction

  virtual function void build_stimulus();
    for( int a = 1; a < 32; a++ ) env.gen.add_instr( a, a - 1, a );   // write xa
    env.gen.add_ctrl( ITEM_DRAIN );
    for( int a = 1; a < 32; a++ ) env.gen.add_instr( 0, a, 32 - a );  // read xa
    env.gen.add_ctrl( ITEM_DRAIN );
    env.gen.add_instr( 0, 1, 2, CAUSE_BRANCH, 15 );                   // flush
    for( int a = 16; a < 32; a++ ) env.gen.add_instr( a, a, 1 );      // younger writes
    env.gen.add_ctrl( ITEM_DRAIN );
    for( int a = 1; a < 32; a++ ) env.gen.add_instr( 0, a, 0 );       // read again
    env.gen.add_ctrl( ITEM_DRAIN );
  endfunction

  virtual function void check_scenario();
    bit [5:0] committed [32];   // last committed register of each xa
    bit       renamed   [32];
    int unsigned readers = 0;
    for( int a = 0; a < 32; a++ ) committed[a] = a;   // reset mapping

    // Every reader here is issued after a DRAIN (nothing in flight), so it
    // must map to the last COMMITTED write of its register. This is
    // tracked from commit events, independently of the model.
    foreach( env.sb.log[i] ) begin
      sb_record r = env.sb.log[i];
      if( ( r.kind == MON_COMMIT ) && r.wen && ( r.waddr != 0 ) ) committed[r.waddr] = r.preg;
      if( ( r.kind == MON_RENAME ) && ( r.areg != 0 ) ) renamed[r.areg] = 1;
      if( ( r.kind == MON_RENAME ) && ( r.areg == 0 ) && ( r.src_areg[0] != 0 ) ) begin
        readers++;
        expect_true( r.src_preg[0] == committed[r.src_areg[0]],
          $sformatf( "reader of x%0d at cycle %0d got P%0d, last committed write is P%0d",
                     r.src_areg[0], r.cycle, r.src_preg[0], committed[r.src_areg[0]] ) );
      end
    end
    for( int a = 1; a < 32; a++ )
      expect_true( renamed[a], $sformatf( "x%0d was never renamed", a ) );
    // 31 readers before the flush, the branch itself (reads x1), 31 after.
    expect_true( readers == 63, $sformatf( "expected 63 readers, saw %0d", readers ) );
    expect_true( count( MON_FLUSH ) == 1, "expected one flush" );
  endfunction
endclass
