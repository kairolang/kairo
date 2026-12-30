// An array field of a temporary read beside a call: `make().xs[f()]` and
// `g(make().xs, f())`. The object holding the array is kept for the rest of
// the statement and destroyed once at its end, so the elements are read before
// it ends.

import std::io::println

var trace: string = ""
var made:  i32    = 0
var ended: i32    = 0

fn say(const s: string) {
    trace.push_string(s)
}

/// `n` is negative in an object that was moved from: ending one releases
/// nothing, so `made` and `ended` count the releases alone.
class D {
    var n: i32
    var b: [i32; 4]
    fn D(self, n: i32) {
        self.n = n
        self.b = [n, n, n, n]
        made += 1
    }

    @move fn D(self, other: Self) {
        self.n  = other.n
        self.b  = other.b
        other.n = -other.n
    }

    fn op finally(self) {
        if self.n > 0 {
            say(f"~{self.n} ")
            ended += 1
        }

        self.b[0] = -100
    }

    fn at(const self) -> *const i32 {
        return &self.b[0]
    }

    fn all(const self) -> [const i32;] {
        return self.b
    }

    fn opt(const self) -> *const i32? {
        return &self.b[0]
    }

    fn cursor(const self) -> Cursor {
        return Cursor(self.b)
    }

    fn reader(const self) -> Reader {
        return Reader { p: &self.b[0] }
    }
}

class Cursor {
    var s: [const i32;]
    var i: usize        = 0
    fn Cursor(self, s: [const i32;]) {
        self.s = s
    }

    fn step(self) -> i32 {
        self.i += 1
        return self.s[self.i - 1]
    }
}

struct Reader { var p: *const i32 }

fn mk(n: i32) -> D {
    return D(n)
}

struct Bare {
    var b: [i32; 4] = [5, 6, 7, 8]
}

fn bare() -> Bare {
    return Bare{}
}

/// Runs between the temporary and the read of it, on the stack one that ended
/// too early would have left.
fn n(x: i32) -> i32 {
    say(f"n{x} ")
    var fill: [i32; 64] = [-100; 64]
    return x + fill[x as usize] + 100
}

fn four(const b: [i32; 4], k: i32) -> i32 {
    say("four ")
    return b[0] + k
}

/// `got` is `want`, the trace is `order`, and each value made was released
/// once.
fn ck(const order: string, got: i32, want: i32, code: i32) -> i32 {
    var seen = trace.copy()
    var ok   = seen == order && got == want && made == ended
    if !ok {
        println(
            f"case {code}: got {got} '{seen}', want {want} '{order}', made {made}, released {ended}",
        )
    }

    trace.clear()
    made  = 0
    ended = 0
    return if (ok) => 0 else => 1
}

fn main() -> i32 {
    var r = 0
    var a = mk(3).b[n(1)]
    r += ck("n1 ~3 ", a, 3, 1)
    a = mk(3).b[n(1)] + mk(4).b[n(2)]
    r += ck("n1 n2 ~4 ~3 ", a, 7, 2)
    a = four(mk(3).b, n(1))
    r += ck("n1 four ~3 ", a, 4, 3)
    a = bare().b[n(1)]
    r += ck("n1 ", a, 6, 4)
    a = four(bare().b, n(1))
    r += ck("n1 four ", a, 6, 5)
    return r
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -w -O0 -o %t.exe --cache-dir %t.d
// RUN: %t.exe
// RUN: rm -f %t.exe
// RUN: %kairo %s -w -O2 -o %t.exe --cache-dir %t.d
// RUN: %t.exe
