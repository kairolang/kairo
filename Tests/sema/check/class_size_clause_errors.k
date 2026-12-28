// The `sizeof` of a class is decided in a value predicate, of a member's
// clause and of an extension's: where it is false for the receiver the
// member does not exist, and the use is one error.

struct Quiet {
    var a: i32
}

struct <T> Own {
    var v: T
}

extend <T> Own<T> {
    // CHECK-DAG: :[[@LINE+1]]:{{[0-9]+}}: note [SC153N]: this is false for 'Own<Quiet>'
    pub fn wide(const self) -> i32 requires sizeof T > 100 {
        return 1
    }
}

// CHECK-DAG: :[[@LINE+1]]:{{[0-9]+}}: note [SC153N]: this is false for 'Own<Quiet>'
extend <T> Own<T> requires sizeof T > 100 {
    pub fn far(const self) -> i32 {
        return 2
    }

    pub fn op as (const self) -> string {
        return "s"
    }
}

// CHECK-DAG: :[[@LINE+1]]:{{[0-9]+}}: note [SC153N]: this is false for 'Quiet'
extend Quiet requires sizeof Quiet > 100 {
    pub fn odd(const self) -> i32 {
        return 3
    }
}

fn main() -> i32 {
    var q = Quiet { a: 1 }
    var o = Own<Quiet> { v: q }
    // CHECK-DAG: :[[@LINE+1]]:{{[0-9]+}}: error [SC153E]: 'wide' cannot be called on 'Own<Quiet>'
    var n = o.wide()
    // CHECK-DAG: :[[@LINE+1]]:{{[0-9]+}}: error [SC153E]: 'far' cannot be called on 'Own<Quiet>'
    n += o.far()
    // CHECK-DAG: :[[@LINE+1]]:{{[0-9]+}}: error [SC153E]:
    var u = o as string
    // CHECK-DAG: :[[@LINE+1]]:{{[0-9]+}}: error [SC153E]: 'odd' cannot be called on 'Quiet'
    n += q.odd()
    return n
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
