// Every -fuse-ld= value but `lld` asks for another linker, a path included,
// even one that ends in ld.lld, and is an error on a run that links. An empty
// value keeps clang's behaviour, as does a run that stops before the link.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: echo 'int main(void) { return 3; }' > %t.d/m.c

// RUN: { %kcc %t.d/m.c -fuse-ld=/usr/bin/ld -o %t.d/a 2>&1 || true; } | %FileCheck %s --check-prefix=PATH
// RUN: { %kcc %t.d/m.c -fuse-ld=/usr/bin/ld.lld -o %t.d/a 2>&1 || true; } | %FileCheck %s --check-prefix=LLDPATH
// RUN: { %kcc %t.d/m.c -fuse-ld=ld.lld -o %t.d/a 2>&1 || true; } | %FileCheck %s --check-prefix=NAME
// RUN: { %kcc %t.d/m.c -fuse-ld=lld-link -o %t.d/a 2>&1 || true; } | %FileCheck %s --check-prefix=LINK
// PATH:    kcc: error: -fuse-ld=/usr/bin/ld: the toolchain links only with its bundled lld{{.*}}remove -fuse-ld=/usr/bin/ld
// LLDPATH: kcc: error: -fuse-ld=/usr/bin/ld.lld: the toolchain links only with its bundled lld
// NAME:    kcc: error: -fuse-ld=ld.lld: the toolchain links only with its bundled lld
// LINK:    kcc: error: -fuse-ld=lld-link: the toolchain links only with its bundled lld
// RUN: rm -f %t.d/a
// RUN: not %kcc %t.d/m.c -fuse-ld=/usr/bin/ld -o %t.d/a
// RUN: not test -e %t.d/a

// RUN: { %kcc %t.d/m.c -fuse-ld= -o %t.d/e 2>&1 || true; } | not grep 'bundled lld'
// RUN: %kcc -c %t.d/m.c -fuse-ld=/usr/bin/ld -o %t.d/m.o 2>&1 | not grep 'bundled lld'
