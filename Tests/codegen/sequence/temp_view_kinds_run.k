// A call can hand on the address of something inside the temporary it was made
// on: a pointer, a slice, a cursor, a record or a nullable that holds one. The temporary outlives the statement's later operands, so
// the address is good when it is read: `rd(D(3).at(), n(1))` reads before `D`
// ends. The same holds for an address that leaves an arm of `if`, `match`,
// `??` or `try`, and for a class with no destructor.
// `trace` records each call and destructor in the order they run.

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

class Plain {
    var b: [i32; 4]
    fn Plain(self, n: i32) {
        self.b = [n, n, n, n]
    }

    fn at(const self) -> *const i32 {
        return &self.b[0]
    }

    fn all(const self) -> [const i32;] {
        return self.b
    }
}

struct Refused { var n: i32 }

fn od(n: i32) -> D? {
    if n > 5 {
        return null
    }

    return D(n)
}

fn pd(n: i32) panic(Refused) -> D {
    if n > 5 {
        panic Refused { n: n }
    }

    return D(n)
}

/// Runs between a temporary and the read of it, on the stack one that ended
/// too early would have left.
fn n(x: i32) -> i32 {
    say(f"n{x} ")
    var fill: [i32; 64] = [-100; 64]
    return x + fill[x as usize] + 100
}

fn rd(p: *const i32, k: i32) -> i32 {
    say("rd ")
    return *p + k
}

fn sl(const s: [const i32;], k: i32) -> i32 {
    say("sl ")
    return s[0] + k
}

fn cu(c: Cursor, k: i32) -> i32 {
    say("cu ")
    return c.step() + c.step() + k
}

fn re(const r: Reader, k: i32) -> i32 {
    say("re ")
    return *r.p + k
}

fn op1(p: *const i32?, k: i32) -> i32 {
    say("op ")
    return (if p? => *p else => 0) + k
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

fn kinds() -> i32 {
    var r = 0
    r += ck("", 0, 0, 0)
    var a = rd(D(3).at(), n(1))
    r += ck("n1 rd ~3 ", a, 4, 1)
    a = sl(D(3).all(), n(1))
    r += ck("n1 sl ~3 ", a, 4, 2)
    a = cu(D(3).cursor(), n(1))
    r += ck("n1 cu ~3 ", a, 7, 3)
    a = re(D(3).reader(), n(1))
    r += ck("n1 re ~3 ", a, 4, 4)
    a = op1(D(3).opt(), n(1))
    r += ck("n1 op ~3 ", a, 4, 5)
    a = rd(D(3).reader().p, n(1))
    r += ck("n1 rd ~3 ", a, 4, 7)
    a = rd(D(3).at(), rd(D(4).at(), n(1)))
    r += ck("n1 rd rd ~4 ~3 ", a, 8, 8)
    a = sl(D(3).all()[1..3], n(1))
    r += ck("n1 sl ~3 ", a, 4, 9)
    return r
}

fn plain() -> i32 {
    var a = rd(Plain(3).at(), n(1))
    var r = ck("n1 rd ", a, 4, 20)
    a = sl(Plain(3).all(), n(1))
    r += ck("n1 sl ", a, 4, 21)
    return r
}

fn operators() -> i32 {
    var a = *D(3).at() + n(1)
    var r = ck("n1 ~3 ", a, 4, 30)
    a = D(3).all()[1] + D(4).all()[2]
    r += ck("~4 ~3 ", a, 7, 31)
    a = *D(8).at() / n(2)
    r += ck("n2 ~8 ", a, 4, 32)
    return r
}

fn arms(t: bool) -> i32 {
    var r = 0
    var a = rd(if t => D(3).at() else => D(4).at(), n(1))
    r += ck("n1 rd ~3 ", a, 4, 40)
    a = rd(if !t => D(3).at() else => D(4).at(), n(1))
    r += ck("n1 rd ~4 ", a, 5, 41)
    a = rd(match n(2) { case 2 => D(3).at()  default => D(4).at() }, n(1))
    r += ck("n2 n1 rd ~3 ", a, 4, 42)
    a = op1(od(3)?.opt(), n(1))
    r += ck("n1 op ~3 ", a, 4, 43)
    a = op1(od(6)?.opt(), n(1))
    r += ck("n1 op ", a, 1, 44)
    a = rd(D(3).opt() ?? D(4).at(), n(1))
    r += ck("n1 rd ~3 ", a, 4, 45)
    a = rd(unwrap!(od(3)).at(), n(1))
    r += ck("n1 rd ~3 ", a, 4, 46)
    a = rd(try pd(3).at() catch => D(4).at(), n(1))
    r += ck("n1 rd ~3 ", a, 4, 47)
    a = rd(try pd(6).at() catch => D(4).at(), n(1))
    r += ck("n1 rd ~4 ", a, 5, 48)
    return r
}

fn main() -> i32 {
    return kinds() + plain() + operators() + arms(true)
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -w -O0 -o %t.exe --cache-dir %t.d
// RUN: %t.exe
// RUN: rm -f %t.exe
// RUN: %kairo %s -w -O2 -o %t.exe --cache-dir %t.d
// RUN: %t.exe
