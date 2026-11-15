//========================================================================
// rename_base_test.svh
//========================================================================
// A test is a class. It may override:
//
//   configure()       knobs on the generator, driver and scoreboard
//   build_stimulus()  the item stream (directed and/or random)
//   check_scenario()  test-specific expectations, read from the
//                     scoreboard's event log after the run, proving the
//                     corner case was actually reached
//
// run() is the same for every test.

class rename_base_test;

  string       name = "rename_base_test";
  rename_env   env;
  int unsigned seed;

  function new( rename_env env, int unsigned seed );
    this.env  = env;
    this.seed = seed;
  endfunction

  virtual function void configure();      endfunction
  virtual function void build_stimulus(); endfunction
  virtual function void check_scenario(); endfunction

  // Record a test-level expectation (counts toward error_count).
  function void expect_true( bit cond, string msg );
    env.sb.check( cond, -1, { name, ": ", msg } );
  endfunction

  // Number of logged events of one kind (optionally for one register).
  function int unsigned count( mon_kind_e kind, int areg = -1 );
    count = 0;
    foreach( env.sb.log[i] )
      if( ( env.sb.log[i].kind == kind ) && ( ( areg < 0 ) || ( env.sb.log[i].areg == areg ) ) )
        count++;
  endfunction

  task run();
    bit ok;
    configure();
    build_stimulus();
    env.run();
    env.wait_for_end( ok );
    env.end_checks();
    if( ok ) check_scenario();
    env.report( name, seed );
  endtask

endclass
