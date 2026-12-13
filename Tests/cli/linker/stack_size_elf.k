// Every ELF executable link reserves the main thread's stack: 8 MiB by
// default, --stack-size (bytes, with a K or M suffix) instead, and
// --stack-size=0 passes none (lld's own default).

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-linux-musl
// RUN: %kairo %s --target=x86_64-linux-musl --print-ld-args | %FileCheck %s --check-prefix=DEF
// DEF: -z stack-size=8388608
// RUN: %kairo %s --target=x86_64-linux-musl --print-ld-args --stack-size=2M | %FileCheck %s --check-prefix=MIB
// MIB: -z stack-size=2097152
// RUN: %kairo %s --target=x86_64-linux-musl --print-ld-args --stack-size=64k | %FileCheck %s --check-prefix=KIB
// KIB: -z stack-size=65536
// RUN: %kairo %s --target=x86_64-linux-musl --print-ld-args --stack-size=1000000 | %FileCheck %s --check-prefix=RAW
// RAW: -z stack-size=1000000
// RUN: %kairo %s --target=x86_64-linux-musl --print-ld-args --stack-size=0 | %FileCheck %s --check-prefix=NONE
// NONE-NOT: stack-size
// RUN: { %kairo %s --target=x86_64-linux-musl --print-ld-args --stack-size=3x 2>&1 || true; } | %FileCheck %s --check-prefix=BAD
// BAD: expects an integer, got '3x'
// RUN: { %kairo %s --target=x86_64-linux-musl --print-ld-args --stack-size=4096M 2>&1 || true; } | %FileCheck %s --check-prefix=BIG
// BIG: out of range for a 32-bit integer
