//========================================================================
// blimp_intr.h
//========================================================================
// Utilities for timer and software interrupts
//
// These need a processor with interrupts and a CLINT (ex. v10-sim)

#ifndef BLIMP_INTR_H
#define BLIMP_INTR_H

#include <stdint.h>

// Values of blimp_intr_cause
#define BLIMP_INTR_SOFT  0x80000003
#define BLIMP_INTR_TIMER 0x80000007

// -----------------------------------------------------------------------
// RISCV
// -----------------------------------------------------------------------

#ifdef _RISCV

// Marks a function as an interrupt handler
#define BLIMP_INTR_HANDLER __attribute__( ( interrupt ) )

#ifdef __cplusplus
extern "C" {
#endif

// Take timer and software interrupts with the given handler
void blimp_intr_enable( void ( *handler )( void ) );
void blimp_intr_disable();

// The cause of the interrupt being handled
uint32_t blimp_intr_cause();

// The current time, in cycles
uint64_t blimp_time();

// Raise a timer interrupt once the time reaches the deadline. Setting a
// later deadline clears the interrupt
void blimp_timer_set( uint64_t deadline );

// Raise (1) or clear (0) a software interrupt
void blimp_soft_set( int val );
int  blimp_soft_get();

#ifdef __cplusplus
}
#endif

// -----------------------------------------------------------------------
// Native
// -----------------------------------------------------------------------

#else

// No interrupts
#define BLIMP_INTR_HANDLER
#define blimp_intr_enable( handler ) ( (void) 0 )
#define blimp_intr_disable()         ( (void) 0 )
#define blimp_intr_cause()           0
#define blimp_time()                 0
#define blimp_timer_set( deadline )  ( (void) 0 )
#define blimp_soft_set( val )        ( (void) 0 )
#define blimp_soft_get()             0
#endif

#endif  // BLIMP_INTR_H
