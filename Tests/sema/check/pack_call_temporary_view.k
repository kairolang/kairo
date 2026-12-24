// A temporary written beside the expansion of a pack (`f(D(1), xs...)`) is one
// known argument of the call, whatever the pack holds, so a view of it kept in
// a local dangles as in any other call. The one written ahead of the expansion
// is the first argument, the one after it the last. In `D::pick(d, a, xs...)`
// the first argument is the object the method runs on.

class D {
    var b: [i32; 4]
    fn D(self, n: i32) {
        self.b = [n, n, n, n]
    }

    fn op finally(self) {
        self.b[0] = -100
    }

    fn pick(const self, const a: D, const c: D) -> [const i32;] {
        return a.b
    }

    fn mine(const self, const c: D) -> [const i32;] {
        return self.b
    }
}

class Holder {
    var s: [const i32;]

    fn Holder(self, s: [const i32;]) {
        self.s = s
    }

    fn put(self, s: [const i32;], k: i32) {
        self.s = s
    }
}

fn first(const a: D, const b: D, const c: D) -> [const i32;] {
    return a.b
}

fn last(const a: D, const b: D, const c: D) -> [const i32;] {
    return c.b
}

// CHECK: [[@LINE+2]]:13: error [SC484E]: a slice that borrows a temporary initializes 'v', but the temporary is destroyed at the end of the statement
fn <...T> ahead(...xs: T) -> i32 {
    var v = first(D(1), xs...)
    return v[0]
}

// CHECK: [[@LINE+2]]:13: error [SC484E]: a slice that borrows a temporary initializes 'v'
fn <...T> behind(...xs: T) -> i32 {
    var v = last(xs..., D(1))
    return v[0]
}

// CHECK: [[@LINE+2]]:13: error [SC484E]: a slice that borrows a temporary initializes 'v'
fn <...T> between(...xs: T) -> i32 {
    var v = last(D(1), xs..., D(3))
    return v[0]
}

// CHECK: [[@LINE+3]]:13: error [SC484E]: a slice that borrows a temporary initializes 'v'
fn <...T> after_object(...xs: T) -> i32 {
    var d = D(9)
    var v = D::pick(d, D(1), xs...)
    return v[0]
}

// CHECK: [[@LINE+2]]:13: error [SC484E]: a slice that borrows a temporary initializes 'v'
fn <...T> of_object(...xs: T) -> i32 {
    var v = D::mine(D(1), xs...)
    return v[0]
}

// CHECK: [[@LINE+3]]:20: error [SC484E]: a slice that borrows 'a' is stored by 'put' past the call, but 'a' is destroyed at the end of its block
fn <...T> stored(@inout h: Holder, ...xs: T) {
    var a = [1, 2, 3]
    Holder::put(h, a, xs...)
}

// The view is of another argument, or is read in the same statement.
// CHECK-NOT: error
fn <...T> other(...xs: T) -> i32 {
    var v = last(D(1), xs...)
    return v[0]
}

fn <...T> at_once(...xs: T) -> i32 {
    return first(D(1), xs...)[0]
}

fn <...T> of_local(...xs: T) -> i32 {
    var d = D(9)
    var v = D::pick(D(1), d, xs...)
    return v[0]
}

static shared: D = D(6)

fn <...T> of_global(...xs: T) -> [const i32;] {
    return D::pick(D(1), shared, xs...)
}

fn main() -> i32 {
    var a = D(1)
    var b = D(2)
    return other(a, b) + at_once(a, b) + of_local(a) + of_global(a)[0] - 18
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
