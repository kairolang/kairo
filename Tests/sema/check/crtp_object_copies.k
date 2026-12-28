// The copies of a mixin base that no declaration of a variable shows: a loop's
// binder over yielded pointers, a `case var` binder and a closure's copy of an
// `@inout` parameter are objects of their own, so a `K<Q>` there is outside
// every Q. A binder or a capture that refers to the part where it is is not one.

class <X derives K<X>> K {
    pub var h: i32 = 3
    pub fn me(self) -> *X {
        return &self as *X
    }
}

class Q derives K<Q> { pub var q: i32 = 11 }

class Parts {
    pub var a: Q
    pub var b: Q
    pub fn op in (self) -> yield *K<Q> {
        yield &self.a
        yield &self.b
    }
}

fn loops(p: *Parts) -> i32 {
    var sum = 0
    for *k in *p {
        sum += k->h
    }

    for k in *p {
        sum += k.h
    }

    return sum
}

fn matches(p: *K<Q>) -> i32 {
    match *p {
        case var k {
            return k.h
        }
    }
}

fn closes(@inout k: K<Q>) -> i32 {
    var by_pointer = fn () |*k| -> i32 { return k->h }
    var by_copy    = fn () |k| -> i32 { return k.h }
    return by_pointer() + by_copy()
}

fn main() { }

// --- lit wiring -----------------------------------------------------------

// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: :30:9: error [SC001E]: variable 'k' holds a 'K<Q>' by value, and no 'Q' contains this 'K<Q>'
// CHECK: :39:18: error [SC001E]: variable 'k' holds a 'K<Q>' by value, and no 'Q' contains this 'K<Q>'
// CHECK: :47:29: error [SC001E]: this closure keeps a copy of 'k', a 'K<Q>', and no 'Q' contains this 'K<Q>'
