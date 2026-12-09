// A call of an `@always_inline` function from another module is inlined at
// -O2: `churn`'s body is in main's IR and no call of it is left, where the
// same function without the attribute stays a call.

import lib

fn run(a: u64, b: u64, c: u64) -> u64 {
    return lib::churn(a) + lib::churn(b) * 3 + lib::churn(c) * 7
}

fn main() -> i32 {
    return if (run(1, 2, 3) == 0) => (1) else => 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d && rm -f %t.exe
// RUN: %kairo %s --emit=llvm-ir -O2 --target=x86_64-linux-gnu --cache-dir %t.d/ir
// RUN: %FileCheck %s < %t.d/ir/main.ll
// RUN: not grep -n "call.*5churn" %t.d/ir/main.ll
// CHECK: define {{.*}}@{{.*}}3runE{{.*}}(
// CHECK-NOT: call
// CHECK: ret i64

// RUN: %kairo %s -o %t.exe --cache-dir %t.d/run
// RUN: %t.exe
