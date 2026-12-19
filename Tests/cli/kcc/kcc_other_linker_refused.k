// A request for a linker other than the bundled lld is an error naming the word on a
// run that links, and the fix is to remove it. -fuse-ld=lld stays silent, and a run
// that stops before the link keeps clang's behaviour.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: echo 'int main(void) { return 3; }' > %t.d/m.c

// RUN: { %kcc %t.d/m.c -fuse-ld=bfd -o %t.d/a 2>&1 || true; } | %FileCheck %s --check-prefix=BFD
// RUN: { %kcc %t.d/m.c -fuse-ld=gold -o %t.d/a 2>&1 || true; } | %FileCheck %s --check-prefix=GOLD
// RUN: { %kcc %t.d/m.c -fuse-ld=ld -o %t.d/a 2>&1 || true; } | %FileCheck %s --check-prefix=LD
// RUN: { %kcc %t.d/m.c -fuse-ld=mold -o %t.d/a 2>&1 || true; } | %FileCheck %s --check-prefix=MOLD
// RUN: { %kcc %t.d/m.c --ld-path=/usr/bin/ld -o %t.d/a 2>&1 || true; } | %FileCheck %s --check-prefix=LDPATH
// BFD:    kcc: error: -fuse-ld=bfd: the toolchain links only with its bundled lld{{.*}}remove -fuse-ld=bfd
// GOLD:   kcc: error: -fuse-ld=gold: the toolchain links only with its bundled lld{{.*}}remove -fuse-ld=gold
// LD:     kcc: error: -fuse-ld=ld: the toolchain links only with its bundled lld{{.*}}remove -fuse-ld=ld
// MOLD:   kcc: error: -fuse-ld=mold: the toolchain links only with its bundled lld{{.*}}remove -fuse-ld=mold
// LDPATH: kcc: error: --ld-path=/usr/bin/ld: the toolchain links only with its bundled lld{{.*}}remove --ld-path=/usr/bin/ld

// The error stops the build: no executable is written.
// RUN: rm -f %t.d/a
// RUN: not %kcc %t.d/m.c -fuse-ld=bfd -o %t.d/a
// RUN: not test -e %t.d/a

// -fuse-ld=lld is what the link does: silent, and the program runs.
// RUN: rm -f %t.d/run
// RUN: %kcc %t.d/m.c -fuse-ld=lld -o %t.d/run 2> %t.d/run.err
// RUN: not grep -e 'argument unused' -e 'error' %t.d/run.err
// RUN: %t.d/run; test $? -eq 3

// A run that does not link keeps clang's behaviour: no refusal.
// RUN: %kcc -c %t.d/m.c -fuse-ld=bfd -o %t.d/m.o 2>&1 | not grep 'bundled lld'
