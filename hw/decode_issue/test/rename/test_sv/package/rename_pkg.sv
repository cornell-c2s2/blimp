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
  `include "hw/decode_issue/test/rename/test_sv/components/rename_txn.svh"
  `include "hw/decode_issue/test/rename/test_sv/components/rename_model.svh"
  `include "hw/decode_issue/test/rename/test_sv/components/rename_generator.svh"
  `include "hw/decode_issue/test/rename/test_sv/components/rename_driver.svh"
  `include "hw/decode_issue/test/rename/test_sv/components/rename_monitor.svh"
  `include "hw/decode_issue/test/rename/test_sv/components/rename_scoreboard.svh"
  `include "hw/decode_issue/test/rename/test_sv/components/rename_coverage.svh"
  `include "hw/decode_issue/test/rename/test_sv/components/rename_env.svh"

  // Tests
  `include "hw/decode_issue/test/rename/test_sv/tests/rename_base_test.svh"
  `include "hw/decode_issue/test/rename/test_sv/tests/rename_random_tests.svh"
  `include "hw/decode_issue/test/rename/test_sv/tests/rename_directed_tests.svh"

  // Test factory: +TEST=<name> on the command line picks one.
  function automatic rename_base_test create_test( string name, rename_env env,
                                                   int unsigned seed );
    case( name )
      "test_back_to_back_same_dest": begin test_back_to_back_same_dest t = new( env, seed ); return t; end
      "test_raw_multi_writer":       begin test_raw_multi_writer       t = new( env, seed ); return t; end
      "test_x0":                     begin test_x0                     t = new( env, seed ); return t; end
      "test_free_list_empty":        begin test_free_list_empty        t = new( env, seed ); return t; end
      "test_flush_recovery":         begin test_flush_recovery         t = new( env, seed ); return t; end
      "test_all_registers":          begin test_all_registers          t = new( env, seed ); return t; end
      "test_random_reuse": begin test_random_reuse t = new( env, seed ); return t; end
      "test_random_flush": begin test_random_flush t = new( env, seed ); return t; end
      default: return null;
    endcase
  endfunction

endpackage

`endif // RENAME_PKG_SV
