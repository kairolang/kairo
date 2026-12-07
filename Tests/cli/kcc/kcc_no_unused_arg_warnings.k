// kcc takes what clang takes without a word: a command clang accepts
// silently draws no "argument unused during compilation" from kcc, not for
// the user's flags and not for the header-search words kcc adds itself.
//
// -nostdinc / -nostdlibinc / -nostdinc++ turn the standard roots off as under
// clang: -nostdinc all of them and the builtins, -nostdlibinc all but the
// builtins. A plain compile still reaches the C library.
//
// -fuse-ld=lld on a run that compiles and links is the link's word: kcc's link
// is lld, so the compile never sees it. On a -c run it is unused, and kcc says
// so as clang does.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: echo 'int main(void) { return 0; }' > %t.d/m.c
// RUN: echo '#include <stdio.h>' > %t.d/libc.c
// RUN: echo '#include <stddef.h>' > %t.d/builtin.c
// RUN: echo '' > %t.d/empty.c

// -nostdinc, C and C++: no warning for kcc's own isolation words.
// RUN: %kcc -nostdinc -c -x c %t.d/empty.c -o %t.d/a.o 2> %t.d/nostdinc_c.err
// RUN: not grep 'argument unused' %t.d/nostdinc_c.err
// RUN: %kcc -nostdinc -c -x c++ %t.d/empty.c -o %t.d/b.o 2> %t.d/nostdinc_cxx.err
// RUN: not grep 'argument unused' %t.d/nostdinc_cxx.err
// RUN: %kcc -nostdlibinc -c -x c %t.d/empty.c -o %t.d/c.o 2> %t.d/nostdlibinc.err
// RUN: not grep 'argument unused' %t.d/nostdlibinc.err
// RUN: %kcc -nostdinc++ -c -x c++ %t.d/empty.c -o %t.d/d.o 2> %t.d/nostdincxx.err
// RUN: not grep 'argument unused' %t.d/nostdincxx.err

// The roots each one turns off.
// RUN: %kcc -c %t.d/libc.c -o %t.d/e.o
// RUN: not %kcc -nostdinc -c %t.d/libc.c -o %t.d/f.o 2>&1 | %FileCheck %s --check-prefix=NOLIBC
// RUN: not %kcc -nostdlibinc -c %t.d/libc.c -o %t.d/g.o 2>&1 | %FileCheck %s --check-prefix=NOLIBC
// NOLIBC: 'stdio.h' file not found
// RUN: %kcc -nostdlibinc -c %t.d/builtin.c -o %t.d/h.o
// RUN: not %kcc -nostdinc -c %t.d/builtin.c -o %t.d/i.o 2>&1 | %FileCheck %s --check-prefix=NOBUILTIN
// NOBUILTIN: 'stddef.h' file not found

// -fuse-ld=lld on a compile and link: silent, and the program runs.
// RUN: rm -f %t.d/m
// RUN: %kcc %t.d/m.c -fuse-ld=lld -o %t.d/m 2> %t.d/fuse_ld.err
// RUN: not grep 'argument unused' %t.d/fuse_ld.err
// RUN: %t.d/m

// On a -c run nothing links: unused, as under clang.
// RUN: %kcc -c %t.d/m.c -fuse-ld=lld -o %t.d/j.o 2>&1 | %FileCheck %s --check-prefix=COMPILE
// COMPILE: argument unused during compilation: '-fuse-ld=lld'
