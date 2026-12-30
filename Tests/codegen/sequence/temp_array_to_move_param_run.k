// An array taken by a `@move` parameter whose type is a type parameter is
// handed on as an rvalue, whether it is a literal the call stands beside or a
// variable: its elements are the callee's to move out. Each element is released
// once, by the callee when it takes it, by the owner of the array when it does
// not: the end of the statement for a literal, the end of its scope for a
// variable. A `const` parameter beside it takes the same array as a place.
// `trace` records each read, body and destructor in the order they run.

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
    fn D(self, n: i32) {
        self.n = n
        made += 1
    }

    @move fn D(self, other: Self) {
        self.n  = other.n
        other.n = -other.n
    }

    fn op finally(self) {
        if self.n > 0 {
            say(f"~{self.n} ")
            ended += 1
        }
    }
}

class Unit {
    fn Unit(self) { }
}

fn n(x: i32) -> i32 {
    say(f"n{x} ")
    return x
}

fn <T> put(@move v: T, k: i32) -> i32 {
    say(f"p{k} ")
    return k
}

fn <T> look(const v: T, k: i32) -> i32 {
    say(f"l{k} ")
    return k
}

fn <T> both(const a: T, @move b: T, k: i32) -> i32 {
    say(f"b{k} ")
    return k
}

fn <T> keep(@inout to: [T], @move v: T, k: i32) -> i32 {
    to.push(v)
    say(f"k{k} ")
    return k
}

class Sink {
    var k: i32
    fn <T> Sink(self, @move v: T, k: i32) {
        self.k = k
        say(f"c{k} ")
    }

    fn <T> take(self, @move v: T, k: i32) -> i32 {
        say(f"t{k} ")
        return self.k + k
    }
}

class <T> Cell {
    var k: i32
    fn Cell(self, k: i32) {
        self.k = k
    }

    fn take(self, @move v: T, k: i32) -> i32 {
        say(f"t{k} ")
        return self.k + k
    }
}

fn <T> literal(@move a: T, @move b: T) -> i32 {
    return put([a, b], n(3)) + n(4)
}

fn <T> named(@move a: T, @move b: T) -> i32 {
    var xs: [T; 2] = [a, b]
    return put(xs, n(3)) + n(4)
}

fn <T> through(@move v: T, k: i32) -> i32 {
    return put(v, k)
}

/// One statement: `order` is what ran, `got` what it computed; everything
/// made was released.
fn ck(const order: string, got: i32, want: i32, const code: string) -> i32 {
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

fn literals() -> i32 {
    var r = 0
    var x = put([D(1), D(2)], 3)
    r += ck("p3 ~2 ~1 ", x, 3, "literal")
    x = put([D(1); 2], 3)
    r += ck("p3 ~1 ~1 ", x, 3, "repeat")
    x = put([D(1), D(2)], n(3)) + n(4)
    r += ck("n3 p3 n4 ~2 ~1 ", x, 7, "literal in a block")
    x = put([D(1); 2], n(3)) + n(4)
    r += ck("n3 p3 n4 ~1 ~1 ", x, 7, "repeat in a block")
    x = put(k: n(3), v: [D(1); 2]) + n(4)
    r += ck("n3 p3 n4 ~1 ~1 ", x, 7, "repeat, arguments out of order")
    x = put([n(1), 2], n(3)) + n(4)
    r += ck("n1 n3 p3 n4 ", x, 7, "ints in a block")
    x = put([n(1); 2], n(3)) + n(4)
    r += ck("n1 n1 n3 p3 n4 ", x, 7, "repeat of ints in a block")
    x = put([[D(1)], [D(2)]], n(3)) + n(4)
    r += ck("n3 p3 n4 ~2 ~1 ", x, 7, "nested in a block")
    x = look([D(1), D(2)], n(3)) + n(4)
    r += ck("n3 l3 n4 ~2 ~1 ", x, 7, "const in a block")
    x = both([D(1), D(2)], [D(5), D(6)], n(3)) + n(4)
    r += ck("n3 b3 n4 ~6 ~5 ~2 ~1 ", x, 7, "const beside")
    x = Sink([D(1), D(2)], n(3)).k + n(4)
    r += ck("n3 c3 n4 ~2 ~1 ", x, 7, "constructor")
    var s = Sink(0, 1)
    x = s.take([D(1), D(2)], n(3)) + n(4)
    r += ck("c1 n3 t3 n4 ~2 ~1 ", x, 8, "method")
    var c = Cell<[D; 2]>(1)
    x = c.take([D(1), D(2)], n(3)) + n(4)
    r += ck("n3 t3 n4 ~2 ~1 ", x, 8, "method of a generic class")
    return r
}

fn variables() -> i32 {
    var r = 0
    var x = 0
    if true {
        var a: [D; 2] = [D(1), D(2)]
        x = put(a, 3)
        say("| ")
    }

    r += ck("p3 | ~2 ~1 ", x, 3, "variable")
    if true {
        var a: [D; 2] = [D(1), D(2)]
        x = put(a, n(3)) + n(4)
        say("| ")
    }

    r += ck("n3 p3 n4 | ~2 ~1 ", x, 7, "variable in a block")
    if true {
        var a: [D; 2] = [D(1), D(2)]
        var b: [D; 2] = [D(5), D(6)]
        x = both(a, b, n(3)) + n(4)
        say("| ")
    }

    r += ck("n3 b3 n4 | ~6 ~5 ~2 ~1 ", x, 7, "variable, const beside")
    if true {
        var a: [[D; 1]; 2] = [[D(1)], [D(2)]]
        x = put(a, 3)
        say("| ")
    }

    r += ck("p3 | ~2 ~1 ", x, 3, "nested variable")
    if true {
        var c         = Cell<[D; 2]>(1)
        var a: [D; 2] = [D(1), D(2)]
        x = c.take(a, 3)
        say("| ")
    }

    r += ck("t3 | ~2 ~1 ", x, 4, "variable to a generic class")
    if true {
        var a: [D; 2] = [D(1), D(2)]
        x = Sink(a, 3).k
        say("| ")
    }

    r += ck("c3 | ~2 ~1 ", x, 3, "variable to a constructor")
    var i: [i32; 2] = [1, 2]
    x = put(i, n(3)) + n(4)
    r += ck("n3 p3 n4 ", x, 7, "variable of ints")
    var u: [Unit; 2] = [Unit(), Unit()]
    x = put(u, n(3)) + n(4)
    r += ck("n3 p3 n4 ", x, 7, "variable of a type with no size")
    return r
}

fn bodies() -> i32 {
    var r = 0
    var x = literal(D(1), D(2))
    r += ck("n3 p3 n4 ~2 ~1 ", x, 7, "literal in a generic body")
    x = literal(1, 2)
    r += ck("n3 p3 n4 ", x, 7, "literal of ints in a generic body")
    x = named(D(1), D(2))
    r += ck("n3 p3 n4 ~2 ~1 ", x, 7, "variable in a generic body")
    x = named(1, 2)
    r += ck("n3 p3 n4 ", x, 7, "variable of ints in a generic body")
    x = through([D(1), D(2)], n(3)) + n(4)
    r += ck("n3 p3 n4 ~2 ~1 ", x, 7, "passed on")
    return r
}

/// The callee moves the elements out: the array left behind releases none.
fn taken() -> i32 {
    var r = 0
    var x = 0
    if true {
        var to: [[D; 2]]
        x = keep(&to, [D(1), D(2)], n(3)) + n(4)
        say("| ")
    }

    r += ck("n3 k3 n4 | ~2 ~1 ", x, 7, "literal taken")
    if true {
        var to: [[D; 2]]
        x = keep(&to, [D(1); 2], n(3)) + n(4)
        say("| ")
    }

    r += ck("n3 k3 n4 | ~1 ~1 ", x, 7, "repeat taken")
    var a: [D; 2] = [D(1), D(2)]
    if true {
        var to: [[D; 2]]
        x = keep(&to, a, 3)
        say(f"{to[0][0].n}{to[0][1].n} | ")
    }

    r += ck("k3 12 | ~2 ~1 ", x, 3, "variable taken")
    var i:   [i32; 2]   = [1, 2]
    var is_: [[i32; 2]]
    x = keep(&is_, i, 3)
    r += ck("k3 ", x + is_[0][1], 5, "variable of ints taken")
    return r
}

fn main() -> i32 {
    return literals() + variables() + bodies() + taken()
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -w -O0 -o %t.exe --cache-dir %t.d
// RUN: %t.exe
// RUN: rm -f %t.exe
// RUN: %kairo %s -w -O2 -o %t.exe --cache-dir %t.d
// RUN: %t.exe
