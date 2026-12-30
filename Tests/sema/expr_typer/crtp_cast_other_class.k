// `p as *T` in a generic body needs no check only where the type of p names
// T itself (`*K<T>`). `T derives B` makes every T a B, but a *B may point to
// a B of another class: SC091E, with the form that says it for a B that has a
// virtual method (the checked cast) and for one that has none (the claim in
// `unsafe`). crtp_cast_named_source_run.k is the working side.

class B { pub var x: i32 = 1 }

class V {
    pub var x: i32 = 1
    pub virtual fn k(const self) -> i32 {
        return 0
    }
}

class <A> G { pub var x: i32 = 1 }

fn <T derives B> plain(p: *B) -> *T {
    return p as *T
}

fn <T derives B> fixed(p: *const B) -> *const T {
    return p as *const T
}

fn <T derives B> still(p: *B) -> *T {
    return p as static *T
}

fn <T derives V> polymorphic(p: *V) -> *T {
    return p as *T
}

// The source is a generic, but of another type than T.
fn <T derives G<i32>> other_argument(p: *G<i32>) -> *T {
    return p as *T
}

class <X derives B> Holder {
    pub fn f(self, p: *B) -> *X {
        return p as *X
    }
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------

// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: :19:12: error [SC091E]: cannot cast '*B' to '*T': every 'T' is a 'B', but a 'B' need not be a 'T'
// CHECK-NEXT: :19:12: note [I900N]: 'B' has no virtual method, so the class of the object cannot be checked; 'unsafe (p as unsafe *T as *T)' is your claim that it is a 'T'
// CHECK: :23:12: error [SC091E]: cannot cast '*const B' to '*const T': every 'T' is a 'B', but a 'B' need not be a 'T'
// CHECK-NEXT: :23:12: note [I900N]: 'B' has no virtual method, so the class of the object cannot be checked; 'unsafe (p as unsafe *const T as *const T)' is your claim that it is a 'T'
// CHECK: :27:12: error [SC091E]: cannot cast '*B' to '*T': every 'T' is a 'B', but a 'B' need not be a 'T'
// CHECK: :31:12: error [SC091E]: cannot cast '*V' to '*T': every 'T' is a 'V', but a 'V' need not be a 'T'
// CHECK-NEXT: :31:12: note [I900N]: 'as *T?' checks the class of the object and is null when it is not a 'T'
// CHECK: :36:12: error [SC091E]: cannot cast '*G<i32>' to '*T': every 'T' is a 'G<i32>', but a 'G<i32>' need not be a 'T'
// CHECK: :41:16: error [SC091E]: cannot cast '*B' to '*X': every 'X' is a 'B', but a 'B' need not be a 'X'
