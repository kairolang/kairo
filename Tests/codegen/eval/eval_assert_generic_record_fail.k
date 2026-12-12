// An assertion in a generic record body is checked per instance: Cell<i32>
// satisfies it, Cell<Big> does not, and only that instance is the error.

struct Big {
    var a: u64
    var b: u64
}

struct <T> Cell {
    var value: T
    eval assert sizeof T <= 8, "Cell holds at most a word"
}

fn main() -> i32 {
    var small = Cell<i32>{value: 1}
    var big = Cell<Big>{value: Big{a: 2, b: 3}}
    return small.value + (big.value.a as i32) - 3
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s -o %t.exe 2>&1 || true; } | %FileCheck %s
// CHECK: error [CL001E]: static assertion failed{{.*}}: Cell holds at most a word
// CHECK-NOT: error [CL001E]
