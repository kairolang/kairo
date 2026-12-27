// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe 2>&1 | %FileCheck %s --allow-empty --implicit-check-not="error ["
// RUN: %t.exe
//
// What may follow `= default`: a line end, `;`, `}`, a comment, the end of the
// file, and a token that begins a new statement or declaration on the same line.
// A line that starts with `(` or `[` is a statement of its own

var calls: i32 = default // a line comment
var g_block: i32 = default /* a block comment */

struct Fields {
    var a: i32 = default var b: i32 = 2
    var c: i32 = default; var d: i32 = 4
    var e: i32 = default /* one */ // two
}

struct Closed { var a: i32 = default }

fn side() -> i32 {
    calls += 1
    return 7
}

fn braced() -> i32 {
    if calls == 0 { var a: i32 = default }
    return 0
}

fn main() -> i32 {
    var a: i32 = default side()
    if a != 0 || calls != 1 {
        return 1
    }

    var b: i32 = default
    (side())
    if b != 0 || calls != 2 {
        return 2
    }

    var c: i32 = default
    [side()]
    if c != 0 || calls != 3 {
        return 3
    }

    var d: i32 = default; side()
    if d != 0 || calls != 4 {
        return 4
    }

    for var i: i32 = default; i < 2; ++i {
        side()
    }

    var s = Fields()
    if calls != 6 || s.a != 0 || s.b != 2 || s.c != 0 || s.d != 4 || s.e != 0 {
        return 5
    }

    return braced() + Closed().a + g_block + g_end
}

var g_end: i32 = default