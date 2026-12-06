// A safe and an unsafe `op +` with the same parameters: operator syntax
// runs the safe one in any scope, `unsafe a.op+(b)` the unsafe one. Which
// one ran is printed.

import std::io::println

struct V { var x: i32 }

extend V {
    fn op +(self, o: V) -> V { println("add safe"); return V { x: 1 } }
    fn op +(self, o: V) unsafe -> V { println("add unsafe"); return V { x: 2 } }
}

fn main() -> i32 {
    var a = V { x: 1 }
    var b = a + a
    var c = unsafe a.op+(a)
    unsafe { var d = a + a }
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not="error [" --implicit-check-not="warning ["
// DIAG: unsafe_operator_pair_run.k:11:5: warning [SC001W]: an unsafe operator is not called by operator syntax
// DIAG-NEXT: unsafe_operator_pair_run.k:10:5: note [SC001N]: operator syntax calls this safe 'op +'
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK: add safe
// CHECK-NEXT: add unsafe
// CHECK-NEXT: add safe
