// `op ()` takes any number of parameters, zero included; `op []` keeps its
// one-operand rule. A call with N arguments binds by ordinary overload
// resolution and runs.

class Fn {
    fn Fn(self) { }

    fn op () (const self) -> i32 {
        return 7
    }

    fn op () (const self, a: i32, b: i32) -> i32 {
        return a + b
    }

    fn op () (const self, a: i32, b: i32, c: i32) -> i32 {
        return a * 100 + b * 10 + c
    }

    // two generic parameters with a requires clause
    fn <A impl Copyable, B impl Copyable> op () (const self, a: A, b: B, k: i32, m: i32) -> i32
      requires __builtin_is_same<A, i64>() && __builtin_is_same<B, i64>() {
        return k * 10 + m
    }
}

fn main() -> i32 {
    const f = Fn()
    if f() != 7 {
        return 1
    }

    if f(2, 3) != 5 {
        return 2
    }

    if f(1, 2, 3) != 123 {
        return 3
    }

    if f(1 as i64, 2 as i64, 5, 6) != 56 {
        return 4
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=TC --allow-empty
// TC-NOT: {{error|warning}}
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
