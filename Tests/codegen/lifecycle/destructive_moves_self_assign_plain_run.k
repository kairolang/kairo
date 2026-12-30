// A local assigned the result of a call it is the first argument of: the call
// takes the old object on every path, so each object ends once. With a later
// argument that panics, in a loop, in a nested call, and with a block ahead of
// the assignment that may leave the local in place.

import std::io::println

var made:  i32       = 0
var ended: i32       = 0
var fails: i32       = 0
var tally: [i32; 64] = [0; 64]

class R {
    pub var id: i32 = 0
    pub fn R(self) { }
    pub fn R(self, id: i32) {
        self.id = id
        made += 1
    }

    @move pub fn R(self, other: Self) {
        self.id  = other.id
        other.id = 0
    }

    pub fn op finally(self) {
        if self.id != 0 {
            ended += 1
            tally[self.id as usize] += 1
        }
    }
}

struct First {
    var a: R
    var n: i32
    var m: i32
}

struct Other {
    var n: i32
    var a: R
    var m: i32
}

// Every value built was destroyed, and none twice.
fn chk(const name: string, c: i32) {
    var twice = 0
    for i in 0..64 {
        if tally[i as usize] > 1 {
            twice += 1
        }

        tally[i as usize] = 0
    }

    if made != ended || twice != 0 {
        println(f"FAIL {name} {c}: made {made} ended {ended} twice {twice}")
        fails += 1
    }

    made  = 0
    ended = 0
}

@no_inline fn may(x: i32) panic -> i32 {
    if x > 0 {
        panic "boom"
    }

    return x
}

@no_inline fn redo(a: R, x: i32) -> R {
    return R(a.id + 10 + x)
}

@no_inline fn redo3(a: R, x: i32, y: i32) -> R {
    return R(a.id + 10 + x + y)
}

@no_inline fn use3(a: R, x: i32, b: i32) -> i32 {
    return a.id + x + b
}

@no_inline fn use2(a: R, x: i32) -> i32 {
    return a.id + x
}

@no_inline fn zero() -> i32 {
    return made - made
}

@no_inline fn again(k: i32, x: i32) -> R {
    return R(k + 10 + x)
}

fn plain(c: i32) panic -> i32 {
    var a = R(1)
    a = redo(a, 1)
    return a.id
}

fn plain_leave(c: i32) panic -> i32 {
    var a = R(1)
    a = redo(a, may(c))
    return a.id
}

fn plain_loop(c: i32) panic -> i32 {
    var a = R(1)
    for i in 0..3 {
        a = redo3(a, may(if i == 2 => c else => 0), may(0))
    }

    return a.id
}

fn plain_break(c: i32) panic -> i32 {
    var a = R(1)
    while true {
        a = redo(a, 1)
        break
    }

    return a.id
}

fn after_call(c: i32) panic -> i32 {
    var a = R(1)
    use3(a, may(c), may(0))
    a = R(2)
    a = redo(a, 1)
    return a.id
}

fn nested(c: i32) panic -> i32 {
    var a = R(1)
    a = redo(redo(a, may(c)), may(0))
    return a.id
}

fn arm_again(c: i32) panic -> i32 {
    var a = R(1)
    try {
        a = redo3(a, may(c), may(0))
    } catch {
        a = R(2)
    }

    return a.id
}

fn own_catch(c: i32) panic -> i32 {
    var a = R(1)
    a = redo3(a, try may(c) catch => 3, may(0))
    return a.id
}

fn left_first(c: bool, d: bool) -> i32 {
    var a = R(1)
    var n = 0
    while true {
        var h = First { a: a, n: ({ if c { break } 2 }), m: zero() }
        n += h.n
        break
    }

    a = again(({ if d { a = R(2)  n = use2(a, 0) } 3 }), 1)
    return a.id
}

fn left_other(c: bool, d: bool) -> i32 {
    var a = R(1)
    var n = 0
    while true {
        var h = Other { a: a, n: ({ if c { break } 2 }), m: zero() }
        n += h.n
        break
    }

    a = again(({ if d { a = R(2)  n = use2(a, 0) } 3 }), 1)
    return a.id
}

fn main() -> i32 {
    for c in 0..2 {
        {
            var r = try plain(c) catch => -1
            chk("plain", c)
        }

        {
            var r = try plain_leave(c) catch => -1
            chk("plain_leave", c)
        }

        {
            var r = try plain_loop(c) catch => -1
            chk("plain_loop", c)
        }

        {
            var r = try plain_break(c) catch => -1
            chk("plain_break", c)
        }

        {
            var r = try after_call(c) catch => -1
            chk("after_call", c)
        }

        {
            var r = try nested(c) catch => -1
            chk("nested", c)
        }

        {
            var r = try arm_again(c) catch => -1
            chk("arm_again", c)
        }

        {
            var r = try own_catch(c) catch => -1
            chk("own_catch", c)
        }

        for d in 0..2 {
            left_first(c == 1, d == 1)
            chk(f"left_first {d}", c)
            left_other(c == 1, d == 1)
            chk(f"left_other {d}", c)
        }
    }

    println(f"fails {fails}")
    return fails
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d %t.o2.d
// RUN: rm -f %t.exe %t.o2.exe %t.out %t.o2.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --input-file=%t.out
// RUN: %kairo %s -O2 -o %t.o2.exe --cache-dir %t.o2.d
// RUN: %t.o2.exe > %t.o2.out
// RUN: %FileCheck %s --check-prefix=OUT --input-file=%t.o2.out
// OUT-NOT: FAIL
// OUT: fails 0
