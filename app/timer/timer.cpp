//========================================================================
// timer.cpp
//========================================================================
// Counts primes while a timer interrupt ticks in the background, and
// occasionally interrupts itself with a software interrupt

#include "utils/blimp_exit.h"
#include "utils/blimp_intr.h"
#include "utils/blimp_wprintf.h"

const int TICK_CYCLES = 2000;

volatile int ticks      = 0;
volatile int soft_intrs = 0;
uint64_t     next_tick;

//------------------------------------------------------------------------
// handler
//------------------------------------------------------------------------
// An interrupt can arrive again just after it is cleared, so check that it
// is real

BLIMP_INTR_HANDLER void handler()
{
  uint32_t cause = blimp_intr_cause();

  if ( cause == BLIMP_INTR_TIMER && blimp_time() >= next_tick ) {
    next_tick += TICK_CYCLES;
    blimp_timer_set( next_tick );
    ticks = ticks + 1;
  }
  else if ( cause == BLIMP_INTR_SOFT && blimp_soft_get() ) {
    blimp_soft_set( 0 );
    soft_intrs = soft_intrs + 1;
  }
}

//------------------------------------------------------------------------
// main
//------------------------------------------------------------------------

bool is_prime( int num )
{
  for ( int i = 2; i * i <= num; i++ ) {
    if ( num % i == 0 )
      return false;
  }
  return num > 1;
}

int main()
{
  uint64_t start = blimp_time();
  next_tick      = start + TICK_CYCLES;
  blimp_timer_set( next_tick );
  blimp_intr_enable( handler );

  int primes = 0;
  for ( int i = 0; i < 1000; i++ ) {
    if ( i % 250 == 0 )
      blimp_soft_set( 1 );
    if ( is_prime( i ) )
      primes++;
  }

  blimp_intr_disable();
  int cycles = (int) ( blimp_time() - start );

  blimp_wprintf( L"Found %d primes in %d cycles\n", primes, cycles );
  blimp_wprintf( L"Took %d timer and %d software interrupts\n", ticks,
                 soft_intrs );

  if ( primes != 168 ) {
    blimp_wprintf( L"\n FAILED: primes != 168\n\n" );
    blimp_exit( 1 );
  }

#ifdef _RISCV
  // The last tick may still be pending
  int missed = cycles / TICK_CYCLES - ticks;
  if ( ( missed != 0 && missed != 1 ) || soft_intrs != 4 ) {
    blimp_wprintf( L"\n FAILED: Wrong number of interrupts\n\n" );
    blimp_exit( 1 );
  }
#endif

  return 0;
}
