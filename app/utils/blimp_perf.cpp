//========================================================================
// blimp_perf.cpp
//========================================================================
// Reading Blimp's performance counters

#include "utils/blimp_perf.h"

#ifdef _RISCV

#define BLIMP_PERF_CSRR( perf, idx ) \
  __asm__ volatile( "csrr %0, %1" : "=r"( perf->count[idx] ) : "i"( 0xB00 + idx ) )

void blimp_perf_read( blimp_perf_t* perf )
{
  perf->count[1] = 0;
  BLIMP_PERF_CSRR( perf, BLIMP_PERF_CYCLE );
  BLIMP_PERF_CSRR( perf, BLIMP_PERF_INSTRET );
  BLIMP_PERF_CSRR( perf, BLIMP_PERF_ISSUE );
  BLIMP_PERF_CSRR( perf, BLIMP_PERF_RECOVERY );
  BLIMP_PERF_CSRR( perf, BLIMP_PERF_FETCH );
  BLIMP_PERF_CSRR( perf, BLIMP_PERF_SERIAL );
  BLIMP_PERF_CSRR( perf, BLIMP_PERF_OPERAND );
  BLIMP_PERF_CSRR( perf, BLIMP_PERF_PREG );
  BLIMP_PERF_CSRR( perf, BLIMP_PERF_SQ );
  BLIMP_PERF_CSRR( perf, BLIMP_PERF_PIPE );
}

#endif  // _RISCV
