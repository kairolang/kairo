// The Kairo runtime a link carries compiles with its own header roots and
// macros, never the user's. On a one-step compile and link, the user's -I
// and -D reach the user's C file only: a user header named like a system one
// (sys/mman.h) does not shadow the one the runtime includes, and a user macro
// does not rewrite the runtime's code. --force-recompile makes the runtime
// compile now rather than come from the toolchain's cache.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, default-sysroot, host-linux
// RUN: rm -rf %t.d && mkdir -p %t.d/inc/sys
// RUN: echo '#error the user header reached the runtime' > %t.d/inc/sys/mman.h
// RUN: echo 'int main(void) { return 5; }' > %t.d/m.c

// RUN: rm -f %t.d/m
// RUN: %kcc -I %t.d/inc -Dsize_t=void %t.d/m.c -heaplib=kairo -Xkairo --force-recompile -o %t.d/m 2> %t.d/m.err
// RUN: not grep 'error' %t.d/m.err
// RUN: %t.d/m; test $? -eq 5
