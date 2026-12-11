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
//
// Split screen (optional): a program that prints while the user types (one
// that reads 0xF000000C) prints into the middle of the line being typed.
// With BLIMP_TERMINAL_SPLIT=1, when such a program runs in a terminal, the
// bottom row is kept for typing and the program's output scrolls above it.
// It needs a terminal that supports scroll regions (DECSTBM), which some,
// such as VS Code's, do not handle well. Piped input or output, and
// programs that only use 0xF0000004, are unaffected.

#include "fl/peripherals/FLTerminal.h"
#include <cerrno>
#include <csignal>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <iostream>
#include <poll.h>
#include <sys/ioctl.h>
#include <unistd.h>

#define TERMINAL_CHAR_ADDR 0xF0000000
#define TERMINAL_UNGETC_ADDR 0xF0000008
#define TERMINAL_PEEK_ADDR 0xF000000C
#define TERMINAL_POP_ADDR 0xF0000010

#define TERMINAL_PEEK_VALID 0x80000000

//------------------------------------------------------------------------
// Split screen
//------------------------------------------------------------------------

static bool                  split_tried = false;
static bool                  split_on    = false;
static int                   split_rows  = 0;
static std::string           split_out;  // output line not yet printed
static std::string           split_in;   // typed line not yet logged
static volatile sig_atomic_t split_resized = 0;

// Written from signal handlers, so prepared in advance
static char split_restore_seq[64];
static int  split_restore_len = 0;

static void term_write( const std::string& s )
{
  std::cout << s;
  std::cout.flush();
}

// Scroll region above the bottom row, and an empty input row with a prompt
static void split_layout()
{
  struct winsize ws;
  if ( ioctl( STDOUT_FILENO, TIOCGWINSZ, &ws ) == 0 && ws.ws_row > 0 )
    split_rows = ws.ws_row;
  term_write( "\x1b[1;" + std::to_string( split_rows - 1 ) + "r" +
              "\x1b[" + std::to_string( split_rows ) + ";1H\x1b[2K> " );

  // Reset the scroll region, and leave the cursor on a fresh bottom line
  split_restore_len = snprintf( split_restore_seq, sizeof( split_restore_seq ),
                                "\x1b[r\x1b[%d;1H\r\n", split_rows );
}

// Print a line at the bottom of the scroll region, then put the cursor back
// where the user is typing
static void split_print_line( const std::string& line )
{
  if ( split_resized ) {
    split_resized = 0;
    split_layout();
  }
  term_write( "\x1b"
              "7\x1b[" +
              std::to_string( split_rows - 1 ) + ";1H\n" + line + "\x1b" + "8" );
}

static void split_restore()
{
  if ( split_on && split_restore_len > 0 ) {
    if ( ::write( STDOUT_FILENO, split_restore_seq, split_restore_len ) < 0 ) {
      // Nothing more can be done
    }
  }
}

static void split_exit()
{
  if ( split_on && !split_out.empty() ) {
    split_print_line( split_out );
    split_out.clear();
  }
  std::cout.flush();
  split_restore();
}

static void split_on_signal( int sig )
{
  split_restore();
  signal( sig, SIG_DFL );
  raise( sig );
}

static void split_on_resize( int )
{
  split_resized = 1;
}

static void split_start()
{
  split_tried = true;

  const char* env = getenv( "BLIMP_TERMINAL_SPLIT" );
  if ( !env || strcmp( env, "1" ) != 0 || !isatty( STDIN_FILENO ) ||
       !isatty( STDOUT_FILENO ) )
    return;

  struct winsize ws;
  if ( ioctl( STDOUT_FILENO, TIOCGWINSZ, &ws ) != 0 || ws.ws_row < 4 )
    return;
  split_rows = ws.ws_row;

  split_on = true;
  split_layout();
  atexit( split_exit );
  for ( int sig : { SIGINT, SIGTERM, SIGHUP, SIGABRT } )
    signal( sig, split_on_signal );
  signal( SIGWINCH, split_on_resize );
}

// Log each line typed above the input row as "> line", and clear the row
static void split_typed( const char* buf, ssize_t n )
{
  for ( ssize_t i = 0; i < n; i++ ) {
    if ( buf[i] == '\n' ) {
      split_print_line( "> " + split_in );
      split_in.clear();
      term_write( "\x1b[" + std::to_string( split_rows ) + ";1H\x1b[2K> " );
    }
    else if ( buf[i] != '\r' ) {
      split_in += buf[i];
    }
  }
}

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
  if ( n > 0 ) {
    stdin_buffer.append( buf, n );
    if ( split_on )
      split_typed( buf, n );
  }
  else if ( n == 0 || ( errno != EINTR && errno != EAGAIN ) ) {
    stdin_eof = true;
  }
}

//------------------------------------------------------------------------
// read
//------------------------------------------------------------------------
// After the end of input, a waiting read adds a missing final newline,
// then returns a newline every time

void FLTerminal::read( uint32_t addr, uint32_t* data )
{
  if ( addr == TERMINAL_PEEK_ADDR ) {
    if ( !split_tried )
      split_start();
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

  char c = (char) data;
  if ( split_on ) {
    if ( c == '\n' ) {
      split_print_line( split_out );
      split_out.clear();
    }
    else if ( c != '\r' ) {
      split_out += c;
    }
    return;
  }

  std::cout << c;
  if ( c == '\n' ) {
    std::cout.flush();
  }
}
