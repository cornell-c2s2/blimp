//========================================================================
// topdown.cpp
//========================================================================
// Runs a set of kernels and prints a top-down breakdown of each from
// Blimp's performance counters. The counters are not in the functional
// model, so this only runs on the RTL simulators

#include "utils/blimp_exit.h"
#include "utils/blimp_perf.h"
#include "utils/blimp_stdio.h"

extern "C" {
#include "sqrt/sqrt-iter.h"
#include "sqrt/sqrt-recur.h"
}

namespace vvadd_data {
#include "ubmark/vvadd.h"
}

namespace bsearch_data {
#include "ubmark/bsearch.h"
}

//------------------------------------------------------------------------
// Kernels
//------------------------------------------------------------------------

void vvadd( int* dest, int* src0, int* src1, int size )
{
  for ( int i = 0; i < size; i++ )
    dest[i] = src0[i] + src1[i];
}

void vvmul( int* dest, int* src0, int* src1, int size )
{
  for ( int i = 0; i < size; i++ )
    dest[i] = src0[i] * src1[i];
}

void bsearch( int* idxs, int* search_keys, int search_keys_size,
              int* sorted_keys, int sorted_keys_size )
{
  for ( int i = 0; i < search_keys_size; i++ ) {
    int key     = search_keys[i];
    int idx_min = 0;
    int idx_mid = sorted_keys_size / 2;
    int idx_max = sorted_keys_size - 1;

    int done = 0;
    idxs[i]  = -1;
    do {
      int midkey = sorted_keys[idx_mid];

      if ( key == midkey ) {
        idxs[i] = idx_mid;
        done    = 1;
      }

      if ( key > midkey )
        idx_min = idx_mid + 1;
      else if ( key < midkey )
        idx_max = idx_mid - 1;

      idx_mid = ( idx_min + idx_max ) / 2;

    } while ( !done && ( idx_min <= idx_max ) );
  }
}

//------------------------------------------------------------------------
// Runs
//------------------------------------------------------------------------

const int sqrt_size = 8;
int sqrt_inputs[sqrt_size] = { 17, 100, 1000, 2025, 4096, 9999, 12345, 65535 };

int vvadd_dest[100];
int vvmul_dest[100];
int bsearch_idxs[20];
int sqrt_iter_out[sqrt_size];
int sqrt_recur_out[sqrt_size];

void run_empty() {}

void run_vvadd()
{
  vvadd( vvadd_dest, vvadd_data::eval_src0, vvadd_data::eval_src1,
         vvadd_data::eval_size );
}

void run_vvmul()
{
  vvmul( vvmul_dest, vvadd_data::eval_src0, vvadd_data::eval_src1,
         vvadd_data::eval_size );
}

void run_bsearch()
{
  bsearch( bsearch_idxs, bsearch_data::eval_search_keys,
           bsearch_data::eval_search_keys_size,
           bsearch_data::eval_sorted_keys,
           bsearch_data::eval_sorted_keys_size );
}

void run_sqrt_iter()
{
  for ( int i = 0; i < sqrt_size; i++ )
    sqrt_iter_out[i] = sqrt_iter( sqrt_inputs[i] );
}

void run_sqrt_recur()
{
  for ( int i = 0; i < sqrt_size; i++ )
    sqrt_recur_out[i] = sqrt_recur( sqrt_inputs[i] );
}

//------------------------------------------------------------------------
// Checks
//------------------------------------------------------------------------

void fail( const char* name, int i )
{
  blimp_printf( "%s FAILED at index %d\n", name, i );
  blimp_exit( 1 );
}

void check_results()
{
  for ( int i = 0; i < vvadd_data::eval_size; i++ ) {
    if ( vvadd_dest[i] != vvadd_data::eval_ref[i] )
      fail( "vvadd", i );
    if ( vvmul_dest[i] != vvadd_data::eval_src0[i] * vvadd_data::eval_src1[i] )
      fail( "vvmul", i );
  }
  for ( int i = 0; i < bsearch_data::eval_search_keys_size; i++ ) {
    if ( bsearch_idxs[i] != bsearch_data::eval_ref[i] )
      fail( "bsearch", i );
  }
  for ( int i = 0; i < sqrt_size; i++ ) {
    int x = sqrt_inputs[i];
    int r = sqrt_iter_out[i];
    if ( r * r > x || ( r + 1 ) * ( r + 1 ) <= x )
      fail( "sqrt_iter", i );
    if ( sqrt_recur_out[i] != r )
      fail( "sqrt_recur", i );
  }
}

//------------------------------------------------------------------------
// Measurement
//------------------------------------------------------------------------
// Reading the counters also counts, so the cost of measuring an empty
// run is subtracted from every run

blimp_perf_t overhead;

void measure( blimp_perf_t* delta, void ( *run )(),
              const blimp_perf_t* offset )
{
  blimp_perf_t before, after;
  blimp_perf_read( &before );
  run();
  blimp_perf_read( &after );

  for ( int i = 0; i < BLIMP_PERF_NUM; i++ )
    delta->count[i] = after.count[i] - before.count[i] - offset->count[i];
}

//------------------------------------------------------------------------
// Printing
//------------------------------------------------------------------------
// blimp_printf has no floating point, so percentages are printed from
// tenths of a percent

void print_pct( uint32_t n, uint32_t total )
{
  int tenths = ( total == 0 ) ? 0 : (int) ( ( 1000 * n + total / 2 ) / total );
  blimp_printf( " %7d.%d%c", tenths / 10, tenths % 10, '%' );
}

void print_header()
{
  blimp_printf( "\n%10s %8s %10s %10s %10s %10s\n", "", "cycles", "retiring",
                "bad spec", "frontend", "backend" );
}

void print_row( const char* name, const blimp_perf_t* d )
{
  const uint32_t* c = d->count;

  uint32_t cycles   = c[BLIMP_PERF_CYCLE];
  uint32_t retiring = c[BLIMP_PERF_INSTRET];
  uint32_t bad_spec = c[BLIMP_PERF_ISSUE] - c[BLIMP_PERF_INSTRET] +
                      c[BLIMP_PERF_RECOVERY];
  uint32_t frontend = c[BLIMP_PERF_FETCH];
  uint32_t backend  = c[BLIMP_PERF_SERIAL] + c[BLIMP_PERF_OPERAND] +
                      c[BLIMP_PERF_PREG] + c[BLIMP_PERF_SQ] +
                      c[BLIMP_PERF_PIPE];

  blimp_printf( "%10s %8d", name, (int) cycles );
  print_pct( retiring, cycles );
  print_pct( bad_spec, cycles );
  print_pct( frontend, cycles );
  print_pct( backend, cycles );
  blimp_printf( "\n" );
}

//------------------------------------------------------------------------
// main
//------------------------------------------------------------------------

struct kernel_t {
  const char* name;
  void ( *run )();
};

const int num_kernels = 5;

kernel_t kernels[num_kernels] = {
  { "vvadd", run_vvadd },
  { "vvmul", run_vvmul },
  { "bsearch", run_bsearch },
  { "sqrt_iter", run_sqrt_iter },
  { "sqrt_recur", run_sqrt_recur },
};

int main( void )
{
  blimp_perf_t zero = {};
  blimp_perf_t perf[num_kernels];

  measure( &overhead, run_empty, &zero );
  for ( int i = 0; i < num_kernels; i++ )
    measure( &perf[i], kernels[i].run, &overhead );

  check_results();

  print_header();
  for ( int i = 0; i < num_kernels; i++ )
    print_row( kernels[i].name, &perf[i] );
  blimp_printf( "\n" );
}
