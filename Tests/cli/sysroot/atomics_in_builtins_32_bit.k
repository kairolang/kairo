// The atomics-in-builtins-32 quirk puts compiler-rt's atomic.c into the builtins of the
// 32-bit targets whose 8-byte atomics can be a libcall: no lock-free 8-byte op on powerpc
// and mips, an under-aligned u64 on i686 and Arm. Neither musl nor glibc ships a libatomic,
// so without it a packed-struct __atomic_compare_exchange_n on i686 musl fails to link.
// 64-bit targets keep the compiler's inline atomics.
//
// Not covered here: building the i686 root and linking the program, which needs the
// runtimes sources.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell
// RUN: python3 %S/inputs/atomics_quirk_targets.py %S/../../../Scripts | %FileCheck %s
// CHECK-DAG: i686-linux-musl atomics
// CHECK-DAG: armv7-linux-musl atomics
// CHECK-DAG: x86_64-linux-musl none
// CHECK-DAG: aarch64-linux-musl none
// CHECK-DAG: i686-linux-gnu-glibc{{[0-9.]+}} atomics
// CHECK-DAG: armv7-linux-gnueabihf-glibc{{[0-9.]+}} atomics
// CHECK-DAG: x86_64-linux-gnu-glibc{{[0-9.]+}} none
