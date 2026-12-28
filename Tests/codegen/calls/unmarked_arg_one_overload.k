// A call no other overload could take with an `@inout` parameter at the
// argument's place passes the argument as it stands, with no cast.
class R {
    pub var a: i64 = 1
    pub var b: i64 = 0
    pub var c: i64 = 0

    fn R(self) { }
}

fn lone_const(const x: R) -> i64 {
    return x.a
}

fn lone_value(x: i32) -> i32 {
    return x
}

fn lone_inout(@inout x: R) {
    x.a = 2
}

// the `@inout` overload takes two arguments and has no default
fn other_count(const x: R) -> i32 {
    return 1
}

fn other_count(@inout x: R, k: i32) -> i32 {
    return 2 + k
}

// the `@inout` parameter is at another place
fn other_place(const x: R, k: i32) -> i32 {
    return 1
}

fn other_place(const x: R, @inout k: i64) -> i32 {
    return 2
}

fn main() -> i32 {
    var r = R()
    var i = 3
    lone_const(r)
    lone_value(i)
    lone_inout(&r)
    other_count(r)
    other_place(r, 0)
    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --print-ir-no-deps 2>&1 || true; } | %FileCheck %s --check-prefix=CXX
// CXX:     main(
// CXX:     lone_const(r)
// CXX:     lone_value(i)
// CXX:     lone_inout(r)
// CXX:     other_count(r)
// CXX:     other_place(r, 0)
