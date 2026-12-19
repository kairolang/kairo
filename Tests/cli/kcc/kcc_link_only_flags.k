// clang's link words on a run that compiles and links draw no "argument
// unused during compilation" from kcc, as from clang. -pie, -no-pie,
// -static-pie, -rtlib= and -unwindlib= become kairo's own link flags and
// shape the link; -static-libgcc and -shared-libgcc ask for nothing kcc's
// link does not already do. A link word kcc does not honour (-fuse-ld=bfd:
// its link is lld) stays unused, and kcc says so.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, default-sysroot, sysroot-x86_64-linux-musl
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: echo 'int main(void) { return 3; }' > %t.d/m.c

// No warning for any of them, each planned on its own.
// The plans are for one ELF target: a -static-pie link needs rcrt1.o, which not every
// host's default sysroot carries, and -pie / -no-pie only reach an ELF link.
// RUN: %kcc --target=x86_64-linux-musl %t.d/m.c -pie -o %t.d/a -### > %t.d/pie.out 2>&1
// RUN: %kcc --target=x86_64-linux-musl %t.d/m.c -no-pie -o %t.d/a -### > %t.d/nopie.out 2>&1
// RUN: %kcc --target=x86_64-linux-musl %t.d/m.c -static-pie -o %t.d/a -### > %t.d/spie.out 2>&1
// RUN: %kcc --target=x86_64-linux-musl %t.d/m.c -rtlib=libgcc -o %t.d/a -### > %t.d/rtlib.out 2>&1
// RUN: %kcc --target=x86_64-linux-musl %t.d/m.c --rtlib=compiler-rt -unwindlib=libunwind -o %t.d/a -### > %t.d/uw.out 2>&1
// RUN: %kcc --target=x86_64-linux-musl %t.d/m.c -static-libgcc -o %t.d/a -### > %t.d/slg.out 2>&1
// RUN: %kcc --target=x86_64-linux-musl %t.d/m.c -shared-libgcc -o %t.d/a -### > %t.d/shlg.out 2>&1
// RUN: not grep 'argument unused' %t.d/pie.out %t.d/nopie.out %t.d/spie.out %t.d/rtlib.out %t.d/uw.out %t.d/slg.out %t.d/shlg.out

// What each does to the link.
// RUN: %FileCheck %s --check-prefix=PIE < %t.d/pie.out
// RUN: %FileCheck %s --check-prefix=NOPIE < %t.d/nopie.out
// RUN: %FileCheck %s --check-prefix=SPIE < %t.d/spie.out
// RUN: %FileCheck %s --check-prefix=RTLIB < %t.d/rtlib.out
// PIE:       {{^}}ld.lld {{.*}} -pie
// NOPIE:     {{^}}ld.lld
// NOPIE-NOT: {{ }}-pie{{ }}
// SPIE:      {{^}}ld.lld {{.*}} -static -pie --no-dynamic-linker {{.*}}rcrt1.o
// RTLIB:     {{^}}ld.lld {{.*}} -lgcc

// A real compile and link with the words that run on every default sysroot:
// silent, and the program runs.
// RUN: rm -f %t.d/run
// RUN: %kcc %t.d/m.c -pie -static-libgcc -shared-libgcc --rtlib=compiler-rt -o %t.d/run 2> %t.d/run.err
// RUN: not grep 'argument unused' %t.d/run.err
// RUN: %t.d/run; test $? -eq 3

// -fuse-ld=bfd asks for a linker kcc does not use: an error naming the flag.
// RUN: { %kcc %t.d/m.c -fuse-ld=bfd -o %t.d/a -### 2>&1 || true; } | %FileCheck %s --check-prefix=BFD
// BFD: kcc: error: -fuse-ld=bfd: the toolchain links only with its bundled lld
