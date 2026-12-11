//========================================================================
// blimp_perf.h
//========================================================================
// Reading Blimp's performance counters

#ifndef BLIMP_PERF_H
#define BLIMP_PERF_H

#include <stdint.h>

// Counter indices; must match defs/PerfDefs.v
enum {
  BLIMP_PERF_CYCLE    = 0,
  BLIMP_PERF_INSTRET  = 2,
  BLIMP_PERF_ISSUE    = 3,
  BLIMP_PERF_RECOVERY = 4,
  BLIMP_PERF_FETCH    = 5,
  BLIMP_PERF_SERIAL   = 6,
  BLIMP_PERF_OPERAND  = 7,
  BLIMP_PERF_PREG     = 8,
  BLIMP_PERF_SQ       = 9,
  BLIMP_PERF_PIPE     = 10,
  BLIMP_PERF_NUM      = 11
};

typedef struct {
  uint32_t count[BLIMP_PERF_NUM];
} blimp_perf_t;

// -----------------------------------------------------------------------
// RISCV
// -----------------------------------------------------------------------

#ifdef _RISCV

#ifdef __cplusplus
extern "C" {
#endif

// Reads the low 32 bits of each counter
void blimp_perf_read( blimp_perf_t* perf );

#ifdef __cplusplus
}
#endif

// -----------------------------------------------------------------------
// Native
// -----------------------------------------------------------------------

#else

// No counters
static inline void blimp_perf_read( blimp_perf_t* perf )
{
  for ( int i = 0; i < BLIMP_PERF_NUM; i++ )
    perf->count[i] = 0;
}

#endif  // _RISCV

#endif  // BLIMP_PERF_H
