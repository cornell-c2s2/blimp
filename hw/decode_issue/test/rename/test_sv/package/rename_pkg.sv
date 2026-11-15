//========================================================================
// rename_pkg.sv
//========================================================================
// Verification package for the rename stage. Every class lives here
// (included from components/ and tests/), so modules.f is just:
// package, interface, RTL, test_top.

`ifndef RENAME_PKG_SV
`define RENAME_PKG_SV

`include "rename_if.sv"

package rename_pkg;

  `include "components/rename_txn.svh"
  `include "components/rename_model.svh"

endpackage

`endif // RENAME_PKG_SV
