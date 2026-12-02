// `for *x` over a call of a generator whose body is checked per instance
// (`T: type`): a yield the body leaves to the instance names no place
// known at the loop, so `x` points to const and a write through it is
// SC071E, above or below the loop. A yield of the generator's parameter
// is a mutable place there too and keeps a writable `x`.
// RUN: { %kairo -fduck-generics %s --type-check-only 2>&1 || true; } | %FileCheck %s

fn <T: type> twice_above(v: T) -> yield T {
    yield v + v
}

fn main() -> i32 {
    for *a in twice_above(5) {
        // CHECK: for_ptr_over_duck_generator.k:[[@LINE+1]]:9: error [SC071E]: cannot assign to '*a': 'a' points to const
        *a = 1
    }

    for *b in twice_below(5) {
        // CHECK: for_ptr_over_duck_generator.k:[[@LINE+1]]:9: error [SC071E]: cannot assign to '*b': 'b' points to const
        *b = 1
    }

    var t = 0
    for *r in twice_below(4) {
        t += *r
    }

    for *e in param_place(6) {
        *e = 7
    }

    return t
}

fn <T: type> twice_below(v: T) -> yield T {
    yield v + v
}

fn <T: type> param_place(v: T) -> yield T {
    yield v
}

// CHECK-NOT: error
