// The right side of `typeof A ==` and `!=` is a type, as after `as`: a
// nullable, a vector, a fixed array, a pointer, a tuple, a function pointer, a
// map and a set all compare by what they are. Each form is checked on a value
// of that type and on one of another. The type ends where an expression
// would: at `&&`, `||`, a closing paren, the `{` of a body or of a requires
// clause. A name on the right is what it has always been (an alias, a
// primitive, `typeof B`).

fn twice(x: i32) -> i32 {
    return x * 2
}

// each form on a value of the type written, and on one of another type
fn nullable() -> i32 {
    var a: i32? = null
    var b: i32  = 1
    var r       = 0
    eval if typeof a == i32? {
        r += 1
    }

    eval if typeof b == i32? {
        r += 10
    }

    eval if typeof b != i32? {
        r += 100
    }

    return r
}

fn vector() -> i32 {
    var a: [i32] = [1, 2]
    var b: i32   = 1
    var r        = 0
    eval if typeof a == [i32] {
        r += 1
    }

    eval if typeof b == [i32] {
        r += 10
    }

    return r
}

fn array() -> i32 {
    var a: [i32; 3] = [1, 2, 3]
    var b: [i32; 4] = [1, 2, 3, 4]
    var r           = 0
    eval if typeof a == [i32; 3] {
        r += 1
    }

    eval if typeof b == [i32; 3] {
        r += 10
    }

    return r
}

fn pointers() -> i32 {
    var n: i32        = 1
    var p: *i32       = &n
    var q: *const i32 = const &n
    var r             = 0
    eval if typeof p == *i32 {
        r += 1
    }

    eval if typeof q == *i32 {
        r += 10
    }

    eval if typeof q == *const i32 {
        r += 100
    }

    return r
}

fn tuples() -> i32 {
    var t: (i32, bool) = (1, true)
    var u: (i32, i32)  = (1, 2)
    var r              = 0
    eval if typeof t == (i32, bool) {
        r += 1
    }

    eval if typeof u == (i32, bool) {
        r += 10
    }

    return r
}

fn fn_pointers() -> i32 {
    var f: fn(i32) -> i32 = twice
    var n: i32            = 1
    var r                 = 0
    eval if typeof f == fn(i32) -> i32 {
        r += 1
    }

    eval if typeof n == fn(i32) -> i32 {
        r += 10
    }

    return r
}

fn maps_sets() -> i32 {
    var m: {string: i32} = {"a": 1}
    var s: {i32}         = {1}
    var r                = 0
    eval if typeof m == {string: i32} {
        r += 1
    }

    eval if typeof s == {string: i32} {
        r += 10
    }

    eval if typeof s == {i32} {
        r += 100
    }

    return r
}

// where the type ends: an operator, a closing paren, a body, a clause
fn boundaries() -> i32 {
    var a:   i32? = null
    var flag      = true
    var r         = 0
    eval if typeof a == i32? && true {
        r += 1
    }

    eval if false || typeof a == i32? {
        r += 10
    }

    eval if (typeof a == i32?) {
        r += 100
    }

    eval if !(typeof a != i32?) && (typeof a == i32? || false) {
        r += 1000
    }

    const k: bool = eval typeof a == i32?
    if k && flag {
        r += 10000
    }

    return r
}

fn <T> generic(v: T) -> i32 {
    eval if typeof T == i32? {
        return 1
    } else if typeof v == [i32] {
        return 2
    } else {
        return 3
    }
}

fn <T> only_opt(v: T) -> i32 requires typeof T == i32? {
    return 7
}

fn <T> only_opt(v: T) -> i32 requires typeof T != i32? {
    return 8
}

class <T> Box {
    var v: T
    fn Box(self, v: T) {
        self.v = v
    }

    fn pick(self) -> i32 requires typeof T == i32? {
        return 1
    }
}

// a name on the right is what it has always been
type Alias = i32?
fn names() -> i32 {
    var a: i32? = null
    var b: i32  = 1
    var r       = 0
    eval if typeof a == Alias {
        r += 1
    }

    eval if typeof b == i32 {
        r += 10
    }

    eval if typeof a == typeof a {
        r += 100
    }

    eval if typeof a != typeof b {
        r += 1000
    }

    return r
}

fn main() -> i32 {
    if nullable() != 101 {
        return 1
    }

    if vector() != 1 {
        return 2
    }

    if array() != 1 {
        return 3
    }

    if pointers() != 101 {
        return 4
    }

    if tuples() != 1 {
        return 5
    }

    if fn_pointers() != 1 {
        return 6
    }

    if maps_sets() != 101 {
        return 7
    }

    if boundaries() != 11111 {
        return 8
    }

    var o: i32?  = null
    var v: [i32] = [1]
    if generic(o) != 1 || generic(v) != 2 || generic(1) != 3 {
        return 9
    }

    if only_opt(o) != 7 || only_opt(1) != 8 {
        return 10
    }

    if Box<i32?>(o).pick() != 1 {
        return 11
    }

    if names() != 1111 {
        return 12
    }

    return 0
}

// --- lit wiring ---

// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: error
// DIAG-NOT: warning

// RUN: rm -rf %t.exec.d
// RUN: rm -f %t.exec.exe
// RUN: %kairo %s -o %t.exec.exe --cache-dir %t.exec.d
// RUN: %t.exec.exe