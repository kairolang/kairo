// A `for const *x` binder cannot be reseated: `x = &other` is SC071E, with a
// note at the binder, over every iterable shape whose pointee it may write
// through (codegen/iter/const_pointer_binder_writes_run.k). The writes through
// the binder below are accepted.
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["

class Cell {
    pub var v: i32 = 0
}

fn cells(xs: *[Cell]) -> yield *Cell {
    for *c in *xs {
        yield c
    }
}

fn main() -> i32 {
    var cs:   [Cell] = [Cell { v: 1 }]
    var other        = Cell { v: 9 }
    // CHECK: const_pointer_binder_reseat.k:[[@LINE+3]]:9: error [SC071E]: cannot assign to 'c': it is const
    // CHECK-NEXT: const_pointer_binder_reseat.k:[[@LINE+1]]:16: note [I900N]: 'c' declared const here
    for const *c in cells(&cs) {
        c    = &other
        c->v = 2
    }

    var m: {i32: Cell} = {}
    // CHECK: const_pointer_binder_reseat.k:[[@LINE+3]]:9: error [SC071E]: cannot assign to 'v': it is const
    // CHECK-NEXT: const_pointer_binder_reseat.k:[[@LINE+1]]:16: note [I900N]: 'v' declared const here
    for const *v in m.values_mut() {
        v    = &other
        v->v = 3
    }

    var arr: [i32; 2] = [1, 2]
    var z:   i32      = 0
    // CHECK: const_pointer_binder_reseat.k:[[@LINE+3]]:9: error [SC071E]: cannot assign to 'x': it is const
    // CHECK-NEXT: const_pointer_binder_reseat.k:[[@LINE+1]]:16: note [I900N]: 'x' declared const here
    for const *x in arr {
        x  = &z
        *x = 4
    }

    var xs: [i32] = [1, 2]
    var s         = xs[0..2]
    // CHECK: const_pointer_binder_reseat.k:[[@LINE+3]]:9: error [SC071E]: cannot assign to 'y': it is const
    // CHECK-NEXT: const_pointer_binder_reseat.k:[[@LINE+1]]:16: note [I900N]: 'y' declared const here
    for const *y in s {
        y  = &z
        *y = 5
    }

    return 0
}
