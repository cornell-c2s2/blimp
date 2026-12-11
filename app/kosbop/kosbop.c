//========================================================================
// kosbop.c
//========================================================================
// Boots the KOSBOP operating system on BLIMP. crt0 sets up the stack and
// clears .bss, then calls main, which hands over to the kernel

void kernel_main( void );

int main( void )
{
  kernel_main();  // Never returns
  return 0;
}
