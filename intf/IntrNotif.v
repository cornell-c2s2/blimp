//========================================================================
// IntrNotif.v
//========================================================================
// The notification interface for a pending interrupt, which decode issues
// in place of the next instruction

`ifndef INTF_INTR_NOTIF_V
`define INTF_INTR_NOTIF_V

//------------------------------------------------------------------------
// IntrNotif
//------------------------------------------------------------------------

interface IntrNotif;

  // - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - -
  // Signals
  // - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - -

  logic       val;   // An enabled interrupt is pending
  logic [4:0] cause; // mcause code

  // - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - -
  // Module-facing Ports
  // - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - -

  // Publish
  modport pub (
    output val,
    output cause
  );

  // Subscribe
  modport sub (
    input val,
    input cause
  );

endinterface

`endif // INTF_INTR_NOTIF_V
