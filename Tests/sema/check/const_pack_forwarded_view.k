// The elements of a `const` type pack are the function's own copies, passed by
// value, so a view of one ends with the function whether the pack is read in
// place or handed on (`f(xs...)`): what `f` returns of its argument is a view of
// the pack's element. A plain pack refers to the caller's objects, and a
// result that holds no address is a value of its own.

class D {
    var b: [i32; 4]
    fn D(self, n: i32) {
        self.b = [n, n, n, n]
    }

    fn op finally(self) {
        self.b[0] = -100
    }

    fn all(const self) -> [const i32;] {
        return self.b
    }

    fn less(const self, const o: D) -> *const D {
        return &o
    }
}

fn view(const a: D, const b: D) -> [const i32;] {
    return a.all()
}

fn tail(k: i32, const a: D) -> [const i32;] {
    return a.all()
}

fn maybe(const a: D, const b: D) -> *const D? {
    return &a
}

fn sum(const a: D, const b: D) -> i32 {
    return a.b[0] + b.b[0]
}

// CHECK: [[@LINE+2]]:12: error [SC484E]: a slice that borrows 'xs' is returned from the function, but 'xs' is destroyed when the function returns
fn <...T> forwarded(const ...xs: T) -> [const i32;] {
    return view(xs...)
}

// CHECK: [[@LINE+2]]:12: error [SC484E]: a slice that borrows 'xs' is returned from the function
fn <...T> behind(const ...xs: T) -> [const i32;] {
    return tail(1, xs...)
}

// CHECK: [[@LINE+2]]:12: error [SC484E]: a pointer that borrows 'xs' is returned from the function
fn <...T> method(const d: D, const ...xs: T) -> *const D {
    return d.less(xs...)
}

// The type of `v` is the instance's: the function that is called names it.
// CHECK: [[@LINE+3]]:12: error [SC484E]: a slice that borrows 'xs' is returned from the function
fn <...T> through_local(const ...xs: T) -> [const i32;] {
    var v = view(xs...)
    return v
}

// CHECK: [[@LINE+2]]:12: error [SC484E]: a value that borrows 'xs' is returned from the function
fn <...T> nullable(const ...xs: T) -> *const D? {
    return maybe(xs...)
}

// CHECK-NOT: error
fn <...T> plain(...xs: T) -> [const i32;] {
    return view(xs...)
}

fn <...T> number(const ...xs: T) -> i32 {
    return sum(xs...)
}

fn main() -> i32 {
    var a = D(1)
    var b = D(2)
    return plain(a, b)[0] + number(a, b) - 4
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
