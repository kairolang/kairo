// Through a const object whose C++ class template type depends on a Kairo
// type parameter, a const operator, an overload set with a const member, and
// a free operator that takes the object all still resolve, and a non-const
// operator stays usable through a mutable object.
ffi "c++" import "inputs/const_dependent_operator.h"

fn <T> eq_const(const a: Cmp<T>, const b: Cmp<T>) -> bool {
    return a == b
}

fn <T> ne_const(const a: Cmp<T>, const b: Cmp<T>) -> bool {
    return a != b
}

fn <T> eq_both(const a: Both<T>, const b: Both<T>) -> bool {
    return a == b
}

fn <T> eq_freed(const a: Freed<T>, const b: Freed<T>) -> bool {
    return a == b
}

fn <T> add_mut(a: Sum<T>, b: Sum<T>) -> Sum<T> {
    return a + b
}

class <T> Holder {
    var v: Cmp<T>

    fn same(const self, o: Holder<T>) -> bool {
        return self.v == o.v
    }
}

fn main() -> i32 {
    var c1 = Cmp<i32> { v: 1 }
    var c2 = Cmp<i32> { v: 1 }
    var b1 = Both<i32> { v: 2 }
    var b2 = Both<i32> { v: 2 }
    var f1 = Freed<i32> { v: 3 }
    var f2 = Freed<i32> { v: 3 }
    var s1 = Sum<i32> { v: 5 }
    var s2 = Sum<i32> { v: 6 }
    var h1 = Holder<i32> { v: c1 }
    var h2 = Holder<i32> { v: c2 }
    if !eq_const(c1, c2) || ne_const(c1, c2) || !eq_both(b1, b2) {
        return 1
    }

    if !eq_freed(f1, f2) || add_mut(s1, s2).v != 11 {
        return 2
    }

    if !h1.same(h2) {
        return 3
    }

    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --allow-empty --implicit-check-not='error ['
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe
