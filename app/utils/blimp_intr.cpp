//========================================================================
// blimp_intr.cpp
//========================================================================
// Utilities for timer and software interrupts

#include "utils/blimp_intr.h"

#ifdef _RISCV

// CLINT registers
static volatile uint32_t* const msip     = (uint32_t*) 0xF1000000;
static volatile uint32_t* const mtimecmp = (uint32_t*) 0xF1004000;
static volatile uint32_t* const mtime    = (uint32_t*) 0xF100BFF8;

// Timer and software enable bits in mie
#define MIE_MTIE_MSIE 0x88

// Interrupt enable bit in mstatus
#define MSTATUS_MIE 0x8

//------------------------------------------------------------------------
// Interrupts
//------------------------------------------------------------------------

void blimp_intr_enable( void ( *handler )( void ) )
{
  __asm__ volatile( "csrw mtvec, %0" : : "r"( handler ) );
  __asm__ volatile( "csrw mie, %0" : : "r"( MIE_MTIE_MSIE ) );
  __asm__ volatile( "csrsi mstatus, %0" : : "i"( MSTATUS_MIE ) : "memory" );
}

void blimp_intr_disable()
{
  __asm__ volatile( "csrci mstatus, %0" : : "i"( MSTATUS_MIE ) : "memory" );
}

uint32_t blimp_intr_cause()
{
  uint32_t cause;
  __asm__ volatile( "csrr %0, mcause" : "=r"( cause ) );
  return cause;
}

//------------------------------------------------------------------------
// Timer
//------------------------------------------------------------------------

uint64_t blimp_time()
{
  uint32_t hi, lo;
  do {
    hi = mtime[1];
    lo = mtime[0];
  } while ( hi != mtime[1] );  // Low word wrapped between the reads
  return ( (uint64_t) hi << 32 ) | lo;
}

void blimp_timer_set( uint64_t deadline )
{
  mtimecmp[0] = 0xFFFFFFFF;  // Avoid an early interrupt between the writes
  mtimecmp[1] = (uint32_t) ( deadline >> 32 );
  mtimecmp[0] = (uint32_t) deadline;
}

//------------------------------------------------------------------------
// Software interrupts
//------------------------------------------------------------------------

void blimp_soft_set( int val ) { *msip = val; }
int  blimp_soft_get() { return *msip; }

#endif  // _RISCV
