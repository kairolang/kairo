// An archive member's name is bytes, which need not be UTF-8: lld's message about
// a symbol that such a member lacks is reported, and a program that needs no
// more than the member has links.

fn main() { }

// BAD: undefined symbol: missing

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, default-sysroot, llvm-ar, host-linux
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: echo 'int missing(void); int f(void) { return missing(); }' > %t.d/f.c
// RUN: echo 'int g(void) { return 3; }' > %t.d/g.c
// RUN: echo 'int CALL(void); int main(void) { return CALL(); }' > %t.d/main.c
// RUN: %kcc -c %t.d/f.c -o %t.d/f.o && %kcc -c %t.d/g.c -o %t.d/g.o
// RUN: python3 -c "import os, sys; d = os.fsencode(sys.argv[1]); [os.rename(d + n + b'.o', d + n + b'\xe9.o') for n in (b'/f', b'/g')]" %t.d
// RUN: %llvm-ar rcs %t.d/libf.a %t.d/f?.o && %llvm-ar rcs %t.d/libg.a %t.d/g?.o
// RUN: %kcc -DCALL=g %t.d/main.c %t.d/libg.a -o %t.d/app
// RUN: { %t.d/app || echo "status $?"; } | %FileCheck %s --check-prefix=GOOD
// GOOD: status 3
// RUN: not %kcc -DCALL=f %t.d/main.c %t.d/libf.a -o %t.d/bad 2>&1 | %FileCheck %s --check-prefix=BAD
