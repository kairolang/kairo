// The const view only adds the qualifier: a `[const T;]` does not pass
// where a generic callee takes `[T;]` of the same written element.

fn <T> clear(s: [T;], v: T) {
    for var i: usize = 0; i < s.size(); ++i {
        s[i] = v
    }
}

fn main() {
    var v: [i32] = [1, 2]
    var c: [const i32;] = v
    clear<i32>(c, 0)
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: generic_const_view_reject.k:13:5: error [
