// `@must_use` on a function or a method: a call statement that drops its
// result warns (SC268W), naming the function, with a note at the attribute and
// a fix-it that writes `var _ = `. A function without it is not reported, and
// neither is a call whose result is kept, passed on or returned.

@must_use
fn f() -> i32 {
    return 1
}

fn plain() -> i32 {
    return 2
}

@must_use
fn <T> id(x: T) -> T {
    return x
}

@must_use
fn v() { }

fn take(a: i32) { }

class C {
    @must_use
    fn m(self) -> i32 {
        return 3
    }

    @must_use
    static fn s() -> i32 {
        return 4
    }

    fn q(self) -> i32 {
        return 5
    }
}

fn main() -> i32 {
    var c = C()
    f()        // W
    c.m()      // W
    C::s()     // W
    id(5)      // W
    id<i32>(5) // W
    plain()
    c.q()
    v()
    var _ = f()
    var x = f()
    x = c.m()
    take(c.m())
    var _ = id(6)
    return f()
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="SC268W"
// CHECK: must_use_calls.k:43:5: warning [SC268W]: the result of 'f' is dropped, and 'f' is marked '@must_use'
// CHECK-NEXT: must_use_calls.k:{{[0-9]+}}:{{[0-9]+}}: note [I900N]: 'f' was marked '@must_use' here
// CHECK: must_use_calls.k:44:5: warning [SC268W]: the result of 'm' is dropped, and 'm' is marked '@must_use'
// CHECK-NEXT: must_use_calls.k:{{[0-9]+}}:{{[0-9]+}}: note [I900N]: 'm' was marked '@must_use' here
// CHECK: must_use_calls.k:45:5: warning [SC268W]: the result of 's' is dropped, and 's' is marked '@must_use'
// CHECK-NEXT: must_use_calls.k:{{[0-9]+}}:{{[0-9]+}}: note [I900N]: 's' was marked '@must_use' here
// CHECK: must_use_calls.k:46:5: warning [SC268W]: the result of 'id' is dropped, and 'id' is marked '@must_use'
// CHECK-NEXT: must_use_calls.k:{{[0-9]+}}:{{[0-9]+}}: note [I900N]: 'id' was marked '@must_use' here
// CHECK: must_use_calls.k:47:5: warning [SC268W]: the result of 'id' is dropped, and 'id' is marked '@must_use'
// CHECK-NEXT: must_use_calls.k:{{[0-9]+}}:{{[0-9]+}}: note [I900N]: 'id' was marked '@must_use' here
// CHECK: fix-it:"{{.*}}must_use_calls.k":{43:5-43:5}:"var _ = "
