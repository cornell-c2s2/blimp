//========================================================================
// PerfDefs.v
//========================================================================
// Performance counter events and their CSR addresses. Counters follow
// the RISC-V hardware performance monitor: counter N is read at
// mhpmcounterN (0xB00 + N) and its upper half at mhpmcounterNh
// (0xB80 + N), with read-only aliases at 0xC00 + N and 0xC80 + N

`ifndef DEFS_PERFDEFS_V
`define DEFS_PERFDEFS_V

package PerfDefs;

  // - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - -
  // Issue slots
  // - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - -
  // Blimp issues at most one instruction per cycle, so every cycle is one
  // issue slot, and decode reports exactly one of these for it. Top-down
  // level 1, over a region:
  //
  //   Retiring        = instret
  //   Bad speculation = ISSUE - instret + RECOVERY
  //   Frontend bound  = FETCH
  //   Backend bound   = SERIAL + OPERAND + PREG + SQ + PIPE

  typedef enum logic [2:0] {
    SLOT_ISSUE,    // An instruction issued
    SLOT_RECOVERY, // Refilling after a squash, or holding a wrong-path word
                   // that does not decode
    SLOT_FETCH,    // Decode was empty and ready; fetch delivered nothing
    SLOT_SERIAL,   // A CSR or trap instruction is draining or in flight
    SLOT_OPERAND,  // A source operand is not yet complete
    SLOT_PREG,     // No free physical register
    SLOT_SQ,       // A store found the store queue full
    SLOT_PIPE      // The target execute pipe was not ready
  } perf_slot_t;

  // - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - -
  // Counter indices
  // - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - -
  // Index 1 (time) is not implemented and reads 0. Counter
  // PERF_SLOT_BASE + s counts cycles whose slot was s

  // verilator lint_off UNUSEDPARAM
  parameter int PERF_CYCLE         = 0;
  parameter int PERF_INSTRET       = 2;
  parameter int PERF_SLOT_BASE     = 3;  // 3-10, one per perf_slot_t
  parameter int PERF_BRANCH_SQUASH = 11; // Taken branches and jumps, redirected at commit
  parameter int PERF_TRAP_SQUASH   = 12; // Traps, MRET and interrupts
  parameter int PERF_COMPLETE      = 13; // Results written back
  parameter int PERF_MEM_STALL     = 14; // Backend stall, nothing completed, a load outstanding
  parameter int PERF_LOAD_REQ      = 15; // Load requests sent to data memory
  parameter int PERF_LOAD_WAIT     = 16; // Sum over cycles of loads outstanding

  parameter int PERF_NUM_COUNTERS  = 17;
  // verilator lint_on UNUSEDPARAM

  // - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - -
  // CSR address decoding
  // - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - -

  function automatic logic is_counter_csr( input logic [11:0] addr );
    return (( addr[11:8] == 4'hB ) | ( addr[11:8] == 4'hC )) &
           ( addr[6:5] == 2'b00 );
  endfunction

  function automatic logic [4:0] counter_idx( input logic [11:0] addr );
    return addr[4:0];
  endfunction

  function automatic logic counter_hi( input logic [11:0] addr );
    return addr[7];
  endfunction

endpackage

`endif // DEFS_PERFDEFS_V
