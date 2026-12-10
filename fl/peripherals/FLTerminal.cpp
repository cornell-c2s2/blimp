//========================================================================
// FLTerminal.cpp
//========================================================================
// A memory-mapped peripheral for getting user input
//
// Input can be read two ways, from the same buffer:
//
//  - 0xF0000004: returns the next character, waiting for input if there
//    is none, and removes it
//  - 0xF000000C and 0xF0000010: for programs that must keep running while
//    nothing is typed. A read of 0xF000000C returns { 1, 23'b0, char } for
//    the oldest character without removing it, or 0 if none is waiting,
//    and never waits. A write to 0xF0000010 removes that character. Reads
//    have no side effects, so a squashed speculative read takes nothing

#include "fl/peripherals/FLTerminal.h"
#include <cerrno>
#include <iostream>
#include <poll.h>
#include <unistd.h>

#define TERMINAL_CHAR_ADDR 0xF0000000
#define TERMINAL_UNGETC_ADDR 0xF0000008
#define TERMINAL_PEEK_ADDR 0xF000000C
#define TERMINAL_POP_ADDR 0xF0000010

#define TERMINAL_PEEK_VALID 0x80000000

//------------------------------------------------------------------------
// stdin buffer
//------------------------------------------------------------------------

static std::string stdin_buffer = "";
static bool        stdin_eof    = false;

// Add whatever stdin has to the buffer. If block is false, return at once
// when stdin has nothing waiting
static void fill_stdin_buffer( bool block )
{
  if ( stdin_eof )
    return;

  if ( !block ) {
    struct pollfd fd = { STDIN_FILENO, POLLIN, 0 };
    if ( poll( &fd, 1, 0 ) <= 0 )
      return;
  }

  char    buf[256];
  ssize_t n = ::read( STDIN_FILENO, buf, sizeof( buf ) );
  if ( n > 0 )
    stdin_buffer.append( buf, n );
  else if ( n == 0 || ( errno != EINTR && errno != EAGAIN ) )
    stdin_eof = true;
}

//------------------------------------------------------------------------
// read
//------------------------------------------------------------------------
// After the end of input, a waiting read adds a missing final newline,
// then returns a newline every time

void FLTerminal::read( uint32_t addr, uint32_t* data )
{
  if ( addr == TERMINAL_PEEK_ADDR ) {
    if ( stdin_buffer.empty() )
      fill_stdin_buffer( false );
    *data = ( stdin_buffer.empty() )
                ? 0
                : TERMINAL_PEEK_VALID | (unsigned char) stdin_buffer[0];
    return;
  }

  while ( stdin_buffer.empty() && !stdin_eof ) {
    fill_stdin_buffer( true );
  }
  if ( stdin_buffer.empty() ) {
    *data = '\n';
  }
  else {
    *data = stdin_buffer[0];
    stdin_buffer.erase( 0, 1 );
  }
}

//------------------------------------------------------------------------
// write
//------------------------------------------------------------------------

void FLTerminal::write( uint32_t addr, uint32_t data )
{
  if ( addr == TERMINAL_POP_ADDR ) {
    if ( !stdin_buffer.empty() )
      stdin_buffer.erase( 0, 1 );
    return;
  }

  std::cout << (char) data;
  if ( (char) data == '\n' ) {
    std::cout.flush();
  }
}
