// A `typeof` comparison is a compile-time bool wherever one is read: a
// `requires` clause (overloads selected by it included), an `eval if`, an
// `eval` constant, an `eval` expression and an `eval fn`. Its sides are never
// evaluated, so `typeof x` of a run-time local is fine in each. `typeof(T)`
// takes a primitive in the parentheses, and the `{` after an unparenthesized
// last operand opens the body.

struct Pair {
    var a: i32
    var b: i64
}

eval fn <T, U> same() -> bool { return typeof T == typeof U }

class <T> Box {
    var v: T

    fn Box(self, v: T) { self.v = v }
    fn only(self) -> i32 requires typeof T == i32 { return 8 }
}

fn ticks(@inout n: i32) -> i32 {
    n += 1
    return n
}

fn forms() -> i32 {
    var x: i32 = 1
    var p      = Pair { a: 1, b: 2 }
    var r      = 0

    eval if typeof(x) == typeof(i32) { r += 1 } else { r += 100 }
    eval if typeof p.b == typeof x { r += 100 } else { r += 2 }
    eval if (typeof x != typeof p) { r += 4 }

    eval K: bool = typeof x == i32
    eval if K { r += 8 }

    const s: bool = eval typeof x == i32
    const t: bool = eval (typeof p.b != typeof(i64))
    if s && !t { r += 16 }

    var n: i32 = 0
    if typeof ticks(&n) == typeof ticks(&n) && n == 0 { r += 32 }
    if 8 == sizeof p.b { r += 64 }
    return r
}

fn main() -> i32 {
    if pick(1) != 1 { return 1 }
    if pick(Pair { a: 1, b: 2 }) != 2 { return 2 }
    if pick(2.5) != 4 || pick(true) != 4 { return 3 }
    if !same<i32, i32>() || same<i32, i64>() { return 4 }
    if Box<i32>(1).only() != 8 { return 5 }
    // the instance has no `only`; making it is fine
    if Box<i64>(3).v != 3 { return 6 }
    if forms() != 127 { return 7 }
    return 0
}

// declared after the calls: the clauses pick before they are typed
fn <T> pick(x: T) -> i32 requires typeof T == i32 { return 1 }

fn <T> pick(x: T) -> i32 requires typeof T == typeof Pair { return 2 }

fn <T> pick(x: T) -> i32 requires typeof x == f64 || typeof(T) == typeof(bool) { return 4 }

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe
