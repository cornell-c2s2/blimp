//========================================================================
// rename_generator.svh
//========================================================================
// Builds the stimulus stream for one test and sends it to the driver.
// Tests fill the stream with add_instr / add_ctrl (directed) and
// add_random (constrained random, shaped by the knobs below), then run()
// puts every item into the gen2drv mailbox and raises done.

class rename_generator;

  mailbox #(rename_item) gen2drv;
  rename_item            items [$];
  int unsigned           num_instrs = 0; // instruction items (not control)
  bit                    done       = 0;

  // Knobs for add_random (copied into each item before randomize()).
  int unsigned pool_size  = 4;
  int unsigned x0_pct     = 5;
  int unsigned branch_pct = 0;
  int unsigned jal_pct    = 0;
  int unsigned ecall_pct  = 0;
  int unsigned max_delay  = 6;

  function new( mailbox #(rename_item) gen2drv );
    this.gen2drv = gen2drv;
  endfunction

  // One directed instruction. rd = 0 means no destination register.
  function rename_item add_instr( bit [4:0] rd, bit [4:0] rs1 = 0, bit [4:0] rs2 = 0,
                                  flush_cause_e cause = CAUSE_NONE,
                                  int unsigned delay = 1 );
    rename_item it = new();
    it.kind           = ITEM_INSTR;
    it.rd             = rd;
    it.rs1            = rs1;
    it.rs2            = rs2;
    it.cause          = cause;
    it.link           = ( cause == CAUSE_BRANCH ) && ( rd != 0 );
    it.complete_delay = delay;
    items.push_back( it );
    num_instrs++;
    return it;
  endfunction

  function void add_ctrl( item_kind_e kind, int unsigned idle_cycles = 0 );
    rename_item it = new();
    it.kind        = kind;
    it.idle_cycles = idle_cycles;
    items.push_back( it );
  endfunction

  // n constrained-random instructions using the current knobs.
  function void add_random( int unsigned n );
    repeat( n ) begin
      rename_item it = new();
      it.pool_size  = pool_size;
      it.x0_pct     = x0_pct;
      it.branch_pct = branch_pct;
      it.jal_pct    = jal_pct;
      it.ecall_pct  = ecall_pct;
      it.max_delay  = max_delay;
      if( !it.randomize() )
        $fatal( 1, "rename_generator: randomize failed" );
      items.push_back( it );
      num_instrs++;
    end
  endfunction

  task run();
    foreach( items[i] ) gen2drv.put( items[i] );
    done = 1;
  endtask

endclass
