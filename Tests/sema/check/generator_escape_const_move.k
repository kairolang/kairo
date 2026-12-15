// A generator's frame refers to the argument of a `const` record parameter
// and of a `@move` parameter, as it does to `self` and `@inout`
// (functions-generators.mdx, Generator lifetimes). Kept past a temporary
// passed there it is an error, and the note's fix-it names the temporary in a
// `var` above the statement. So is one a plain function made over its own
// `const` argument, one over the slice a vector is viewed as for the call,
// and one returned over a local. A `const` scalar is copied into the frame.

class L { pub var n: i32 = 3 }

fn make() -> L {
    return L()
}

fn by_const(const l: L) -> yield i32 {
    for i in 0..l.n {
        yield i
    }
}

fn by_move(@move l: L) -> yield i32 {
    for i in 0..l.n {
        yield i
    }
}

fn by_scalar(const n: i32) -> yield i32 {
    for i in 0..n {
        yield i
    }
}

fn over(const s: [const i32;]) -> yield i32 {
    for x in s {
        yield x
    }
}

fn wrap(const l: L) -> Yield<i32> {
    return by_const(l)
}

fn ret_local() -> Yield<i32> {
    var l = L()
    return by_const(l)
}

fn two() -> i32 {
    return 2
}

fn main() -> i32 {
    var a = by_const(make())
    var b = by_move(make())
    var c = wrap(make())
    a = by_const(L())

    var v: [i32] = [1, 2]
    var d        = over(v)

    var l  = L()
    var ok = by_const(l)
    var k  = by_scalar(two())
    var s  = 0
    for x in by_const(make()) {
        s += x
    }

    for x in by_move(make()) {
        s += x
    }

    for x in over(v) {
        s += x
    }

    for x in ok {
        s += x
    }

    for x in k {
        s += x
    }

    return s
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: generator_escape_const_move.k:45:12: error [SC484E]: a generator that borrows 'l' is returned from the function, but 'l' is destroyed at the end of its block
// CHECK-NEXT: generator_escape_const_move.k:45:21: note [I900N]: the generator borrows 'l' here
// CHECK: generator_escape_const_move.k:53:13: error [SC484E]: a generator that borrows a temporary initializes 'a', but the temporary is destroyed at the end of the statement
// CHECK-NEXT: generator_escape_const_move.k:53:22: note [I900N]: the generator borrows this temporary
// CHECK-NEXT: fix-it:"{{.*}}generator_escape_const_move.k":{53:5-53:5}:"var tmp = make()\n    "
// CHECK-NEXT: fix-it:"{{.*}}generator_escape_const_move.k":{53:22-53:{{[0-9]+}}}:"tmp"
// CHECK: generator_escape_const_move.k:54:13: error [SC484E]: a generator that borrows a temporary initializes 'b', but the temporary is destroyed at the end of the statement
// CHECK-NEXT: generator_escape_const_move.k:54:21: note [I900N]: the generator borrows this temporary
// CHECK: generator_escape_const_move.k:55:13: error [SC484E]: a generator that borrows a temporary initializes 'c', but the temporary is destroyed at the end of the statement
// CHECK-NEXT: generator_escape_const_move.k:55:18: note [I900N]: the generator borrows this temporary
// CHECK: generator_escape_const_move.k:56:9: error [SC484E]: a generator that borrows a temporary is assigned, but the temporary is destroyed at the end of the statement
// CHECK-NEXT: generator_escape_const_move.k:56:18: note [I900N]: the generator borrows this temporary
// CHECK: generator_escape_const_move.k:59:20: error [SC484E]: a generator that borrows a temporary initializes 'd', but the temporary is destroyed at the end of the statement
// CHECK-NEXT: generator_escape_const_move.k:59:25: note [I900N]: the generator borrows the temporary '[const i32;]' this converts to
