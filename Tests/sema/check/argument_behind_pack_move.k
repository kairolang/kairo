// An argument written behind the expansion of a pack (`f(xs..., d)`) is judged
// by the parameter it reaches, counted from the last one: a `const` parameter
// reads `d`, which stays live, and a `@move` one leaves it moved-from

class D {
    pub var n: i32
    fn D(self, n: i32) {
        self.n = n
    }

    @move fn D(self, other: Self) = default
}

class V {
    pub var q: i64
    fn V(self) {
        self.q = 1
    }

    fn read(const self, a: i64, b: i64, const c: D) -> i64 {
        return a + b + c.n as i64
    }
}

fn read(a: i64, b: i64, const c: D) -> i64 {
    return a + b + c.n as i64
}

fn take(a: i64, const b: D, @move c: D) -> i64 {
    return a + b.n as i64 + c.n as i64
}

// CHECK-NOT: error
fn <...X> after_read(...xs: X) -> i32 {
    var d = D(3)
    read(xs..., d)
    return d.n
}

fn <...X> after_method(...xs: X) -> i32 {
    var d = D(3)
    var v = V()
    V::read(v, xs..., d)
    v.read(xs..., d)
    return d.n
}

// CHECK: [[@LINE+4]]:12: error [SC052E]: 'd' is used after being moved
fn <...X> after_take(...xs: X) -> i32 {
    var d = D(3)
    take(xs..., d)
    return d.n
}

// CHECK-NOT: error
fn main() -> i32 {
    return after_read(1 as i64, 2 as i64) + after_method(1 as i64, 2 as i64)
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
