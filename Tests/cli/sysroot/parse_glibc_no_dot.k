// ksys reads a glibc version written against the gnu environment with no dot
// (`x86_64-linux-gnu2.17`) as that glibc, whole, and not as the digits after
// its first dot. An environment whose own name ends in digits (`gnuabi64`)
// keeps them.
fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: ksys
// RUN: rm -rf %t && mkdir -p %t
// RUN: for t in x86_64-linux-gnu2.17 armv7-linux-gnueabihf2.31 \
// RUN:     x86_64-unknown-linux-gnu2.28 mips64-linux-gnuabi64.2.31; do \
// RUN:   { %ksys --share %t/none probe $t 2>/dev/null || true; } | head -4; done | %FileCheck %s
// CHECK:      name:         x86_64-linux-gnu-glibc2.17
// CHECK:      libc_version: 2.17
// CHECK:      name:         armv7-linux-gnueabihf-glibc2.31
// CHECK:      libc_version: 2.31
// CHECK:      name:         x86_64-linux-gnu-glibc2.28
// CHECK:      libc_version: 2.28
// CHECK:      name:         mips64-linux-gnu-glibc2.31
// CHECK:      libc_version: 2.31
