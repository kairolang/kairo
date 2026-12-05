// A generic function's type pack must be its last generic parameter, as a
// generic type's must: an instance's arguments are one per parameter with
// the pack's elements at the end, so a parameter after the pack would be
// read as one of its elements. SC116E at the pack, and nothing else: no
// element copy blamed on the trailing argument (`u`, a string, while the
// pack's elements are copyable), no bound of the pack checked against it.
// The pack-last control and the variadic enum payloads are in
// pack_last_blame.k: this error stops the later checks of the file.

fn <T> one(x: T) -> i32 {
    return 1
}

interface Named {
    fn name(const self) -> i32
}

struct A { var v: i32 }

extend A impl Named {
    fn name(const self) -> i32 = 1
}

fn <...T, U> after(...args: T, u: U) -> i32 {
    var n = 0
    for arg in args {
        n += one(arg)
    }

    return n
}

fn <...T, ...U> two(...args: T) -> i32 {
    var n = 0
    for arg in args {
        n += one(arg)
    }

    return n
}

fn <...T impl Named, U> named_then(...args: T, u: U) -> i32 {
    return 0
}

fn main() -> i32 {
    var a = after(1, true, u: "s")
    var b = two("s", 1)
    var c = named_then(A { v: 1 }, u: 5)
    return a + b + c
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: pack_not_last_blame.k:24:5: error [SC116E]: a generic function whose type pack is not its last generic parameter is not yet supported
// CHECK-DAG: pack_not_last_blame.k:24:1: note [SC116N]: 'after' has no instance; declare the pack last
// CHECK-DAG: pack_not_last_blame.k:33:5: error [SC116E]: a generic function whose type pack is not its last generic parameter is not yet supported
// CHECK-DAG: pack_not_last_blame.k:33:1: note [SC116N]: 'two' has no instance; declare the pack last
// CHECK-DAG: pack_not_last_blame.k:42:5: error [SC116E]: a generic function whose type pack is not its last generic parameter is not yet supported
// CHECK-DAG: pack_not_last_blame.k:42:1: note [SC116N]: 'named_then' has no instance; declare the pack last
