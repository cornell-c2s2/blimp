//========================================================================
// rename_pkg.sv
//========================================================================
// Verification package for the rename stage. Every class lives here
// (included from components/ and tests/), so modules.f is just:
// package, interface, RTL, test_top.

`ifndef RENAME_PKG_SV
`define RENAME_PKG_SV

package rename_pkg;

  // Components
  `include "components/rename_txn.svh"
  `include "components/rename_model.svh"
  `include "components/rename_generator.svh"
  `include "components/rename_driver.svh"
  `include "components/rename_monitor.svh"
  `include "components/rename_scoreboard.svh"
  `include "components/rename_coverage.svh"
  `include "components/rename_env.svh"

  // Tests
  `include "tests/rename_base_test.svh"
  `include "tests/rename_random_tests.svh"

  // Test factory: +TEST=<name> on the command line picks one.
  function automatic rename_base_test create_test( string name, rename_env env,
                                                   int unsigned seed );
    case( name )
      "test_random_reuse": begin test_random_reuse t = new( env, seed ); return t; end
      "test_random_flush": begin test_random_flush t = new( env, seed ); return t; end
      default: return null;
    endcase
  endfunction

endpackage

`endif // RENAME_PKG_SV
