// A temporary made in a hole of an f-string ends with the statement, wherever
// the f-string stands in it: an argument, a receiver, an operand, the header of
// an `if`, a loop or a `match`, a value returned or yielded, a hole of another
// f-string, a default, an arm that may not run, a hole that panics. A statement
// of a closure called in a hole ends its own.
// `trace` records each read, each text taken (`len`) and each destructor in the
// order they run.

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
    var n:    i32
    var text: string
    fn D(self, n: i32) {
        self.n    = n
        self.text = f"text {n}"
        made += 1
    }

    @move fn D(self, other: Self) {
        self.n    = other.n
        self.text = other.text
        other.n   = -other.n
    }

    fn op finally(self) {
        if self.n > 0 {
            say(f"~{self.n} ")
            ended += 1
        }

        self.text = "<dead>"
    }

    fn text_ptr(const self) -> unsafe *const string {
        return unsafe &self.text
    }
}

/// Prints itself, so a hole can hold the object.
class R {
    var n: i32
    fn R(self, n: i32) {
        self.n = n
        made += 1
    }

    @move fn R(self, other: Self) {
        self.n  = other.n
        other.n = -other.n
    }

    fn op finally(self) {
        if self.n > 0 {
            say(f"~{self.n} ")
            ended += 1
        }
    }

    pub fn repr(const self) -> string {
        say(f"r{self.n} ")
        return f"R{self.n}"
    }
}

struct Bad { var n: i32 }

struct Fields {
    var s: string = f"{g(D(1))}{n(2)}"
}

fn g(const d: D) -> i32 {
    say(f"g{d.n} ")
    return d.n
}

fn pg(const d: D) panic(Bad) -> i32 {
    say(f"p{d.n} ")
    if d.n > 5 {
        panic Bad { n: d.n }
    }

    return d.n
}

fn n(x: i32) -> i32 {
    say(f"n{x} ")
    return x
}

fn len(const s: string) -> i32 {
    say("len ")
    return s.size() as i32
}

fn is(const got: string, const want: string) -> i32 {
    say("is ")
    return if (got == want) => 1 else => 0
}

fn mk(n: i32) -> D {
    return D(n)
}

fn mkr() -> R {
    return R(5)
}

fn four() -> i32 {
    return 4
}

fn word() -> string {
    return "word"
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

fn operands() -> i32 {
    var x = len(f"{g(D(1))}")
    var r = ck("g1 len ~1 ", x, 1, 1)
    x = f"{g(D(10))}".size() as i32 + n(1)
    r += ck("g10 n1 ~10 ", x, 3, 2)
    var s = f"{g(D(1))}" + f"{g(D(2))}"
    r += ck("g1 g2 ~2 ~1 ", s.size() as i32, 2, 3)
    var same = f"{g(D(1))}" == f"{g(D(2))}"
    r += ck("g1 g2 ~2 ~1 ", if (same) => 1 else => 0, 0, 4)
    // a format spec
    x = len(f"{g(D(1)):>4}")
    r += ck("g1 len ~1 ", x, 4, 5)
    // an f-string in a hole
    x = len(f"<{f"{g(D(1))}"}{n(2)}>")
    r += ck("g1 n2 len ~1 ", x, 4, 6)
    x = len(f"{len(f"{g(D(1))}{g(D(2))}")}{g(D(3))}")
    r += ck("g1 g2 len g3 len ~3 ~2 ~1 ", x, 2, 7)
    // two texts of one call
    x = is(f"{g(D(1))}", f"{g(D(1))}{n(2)}")
    r += ck("g1 g1 n2 is ~1 ~1 ", x, 0, 8)
    return r
}

fn headers() -> i32 {
    var r = 0
    var x = 0
    if len(f"{g(D(1))}") == n(1) {
        say("body ")
    }

    r += ck("g1 len n1 ~1 body ", 0, 0, 10)
    while len(f"{g(D(1))}") > x {
        say("b ")
        x += 1
    }

    r += ck("g1 len ~1 b g1 len ~1 ", x, 1, 11)
    x = 0
    for var i = 0; i < len(f"{g(D(10))}"); i += len(f"{g(D(2))}") {
        say("b ")
        x += 1
    }

    r += ck(
        "g10 len ~10 b g2 len ~2 g10 len ~10 b g2 len ~2 g10 len ~10 ",
        x,
        2,
        12,
    )

    match len(f"{g(D(1))}") {
        case 1  { say("arm ") }
        default { say("no ") }
    }

    r += ck("g1 len arm ~1 ", 0, 0, 13)
    match f"{g(D(1))}" {
        case "1" { say("arm ") }
        default  { say("no ") }
    }

    r += ck("g1 arm ~1 ", 0, 0, 14)
    // each round of a body ends its own
    for i in 1..3 {
        x += len(f"{g(D(i))}")
        say("| ")
    }

    r += ck("g1 len ~1 | g2 len ~2 | ", x, 4, 15)
    return r
}

fn count() -> i32 {
    return len(f"{g(D(1))}")
}

fn text() -> string {
    return f"{g(D(1))}{n(2)}"
}

fn brief() -> i32 = len(f"{g(D(1))}")

fn walk() -> yield string {
    yield f"{g(D(1))}{n(2)}"
    say("| ")
}

fn opt(k: i32, const s: string = f"{g(D(1))}{n(2)}") -> i32 {
    return k + s.size() as i32
}

var global: i32    = len(f"{g(D(1))}")
var whole:  string = f"{g(D(1))}{n(2)}"

/// The temporary of a default was read by every hole before it ended.
fn ended_after() -> i32 {
    var ok = trace.starts_with("g1 n2 ")
    trace.clear()
    trace.push_string(if (ok) => "after " else => "early ")
    return 0
}

fn functions() -> i32 {
    var r = ck("g1 len ~1 g1 n2 ~1 ", global + whole.size() as i32, 3, 20)
    var x = count()
    r += ck("g1 len ~1 ", x, 1, 21)
    var s = text()
    r += ck("g1 n2 ~1 ", s.size() as i32, 2, 22)
    x = brief()
    r += ck("g1 len ~1 ", x, 1, 23)
    x = 0
    for y in walk() {
        say("b ")
        x += y.size() as i32
    }

    r += ck("g1 n2 b ~1 | ", x, 2, 24)
    x = opt(1)
    r += ended_after() + ck("after ", x, 3, 25)
    var f = Fields { }
    r += ended_after() + ck("after ", f.s.size() as i32, 2, 26)
    x = len(
        f"{(fn () -> i32 { var k = g(D(1)) + n(2); return k + n(4); })()}{g(D(3))}",
    )

    r += ck("g1 n2 ~1 n4 g3 len ~3 ", x, 2, 27)
    return r
}

fn arms(yes: bool, none: i32?) -> i32 {
    var r = 0
    var x = 0
    var a = !yes && len(f"{g(D(1))}") == 1
    r += ck("", if (a) => 1 else => 0, 0, 30)
    a = yes && len(f"{g(D(1))}") == n(1)
    r += ck("g1 len n1 ~1 ", if (a) => 1 else => 0, 1, 31)
    a = yes || len(f"{g(D(1))}") == 1
    r += ck("", if (a) => 1 else => 0, 1, 32)
    x = (none ?? len(f"{g(D(1))}")) + n(2)
    r += ck("g1 len n2 ~1 ", x, 3, 33)
    x = (if (yes) => len(f"{g(D(1))}") else => len(f"{g(D(2))}")) + n(2)
    r += ck("g1 len n2 ~1 ", x, 3, 34)
    // the arm is in the hole
    x = len(f"{if (yes) => g(D(1)) else => g(D(2))}{n(3)}")
    r += ck("g1 n3 len ~1 ", x, 2, 35)
    return r
}

/// The text is a copy: it is right after what it was read from has ended.
fn pointers(yes: bool) -> i32 {
    var x = is(f"{*mk(1).text_ptr()}{n(2)}", "text 12")
    var r = ck("n2 is ~1 ", x, 1, 40)
    x = is(
        f"{*(if (yes) => mk(1).text_ptr() else => mk(2).text_ptr())}{n(3)}",
        "text 13",
    )

    r += ck("n3 is ~1 ", x, 1, 41)
    var s = f"{*mk(1).text_ptr()}{n(2)}"
    r += ck("n2 ~1 is ", is(s, "text 12"), 1, 42)
    return r
}

fn panics() -> i32 {
    var x = is(
        f"{*mk(4).text_ptr()}{try pg(D(6)) catch => 7}{g(D(3))}",
        "text 473",
    )

    var r = ck("p6 g3 is ~3 ~6 ~4 ", x, 1, 50)
    x = try len(f"{g(D(1))}{g(D(2))}{pg(D(6))}{g(D(3))}") catch => 9
    r += ck("g1 g2 p6 ~6 ~2 ~1 ", x, 9, 51)
    return r
}

interface Numbered {
    static fn make(n: i32) -> Self
    fn num(const self) -> i32
}

extend D impl Numbered {
    static fn make(n: i32) -> Self {
        return D(n)
    }

    fn num(const self) -> i32 {
        return self.n
    }
}

fn <T impl Numbered> read(const t: T) -> i32 {
    say(f"g{t.num()} ")
    return t.num()
}

/// `like` gives `T` to infer.
fn <T impl Numbered> generic(const like: T) -> i32 {
    var x = len(f"{read(T::make(1))}{read(T::make(2))}")
    say("| ")
    return x
}

/// A hole of the parameter's type beside one with a temporary.
fn <T> printed(make: fn() -> T, by: T) -> i32 {
    return len(f"{make()}{by}{g(D(1))}")
}

fn generics() -> i32 {
    var x = 0
    {
        var d = D(9)
        x = generic(d) + generic<D>(d)
    }

    var r = ck("g1 g2 len ~2 ~1 | g1 g2 len ~2 ~1 | ~9 ", x, 4, 60)
    x = printed(four, 40) + printed<i32>(four, 40)
    r += ck("g1 len ~1 g1 len ~1 ", x, 8, 61)
    x = printed(word, "word") + printed<string>(word, "word")
    r += ck("g1 len ~1 g1 len ~1 ", x, 18, 62)
    x = printed(mkr, R(8))
    r += ck("r5 r8 g1 len ~1 ~5 ~8 ", x, 5, 63)
    // the object itself, in a hole of a body that is not generic
    x = len(f"{R(5)}{n(2)}")
    r += ck("r5 n2 len ~5 ", x, 3, 64)
    return r
}

fn main() -> i32 {
    var r = functions()
    r += operands() + headers() + arms(true, null) + pointers(true) + panics()
    return r + generics()
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -w -O0 -o %t.exe --cache-dir %t.d
// RUN: %t.exe
// RUN: rm -f %t.exe
// RUN: %kairo %s -w -O2 -o %t.exe --cache-dir %t.d
// RUN: %t.exe
