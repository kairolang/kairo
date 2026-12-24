// An f-string in the declaration of a C-style `for` ends the temporaries of its
// holes when its text is built, before the loop starts, and a temporary
// beside it lives until the loop ends. A closure called there ends the
// temporaries of its own statements.

import std::io::println

var trace: string = ""
var made:  i32    = 0
var ended: i32    = 0

fn say(const s: string) {
    trace.push_str(s)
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

    fn all(const self) -> [const i32;] {
        return self.b
    }
}

fn g(const d: D) -> i32 {
    say(f"g{d.n} ")
    return d.n
}

fn n(x: i32) -> i32 {
    say(f"n{x} ")
    return x
}

/// The value read is -100 when the temporary behind `s` has ended.
fn head(s: [const i32;], k: i32) -> i32 {
    return s[0]
}

fn view(s: [const i32;], k: i32) -> [const i32;] {
    return s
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

fn len(const s: string) -> i32 {
    return s.size() as i32
}

fn plus(s: [const i32;], k: i32) -> i32 {
    return s[0] + k
}

interface Numbered {
    static fn make(n: i32) -> Self
    fn nums(const self) -> [const i32;]
}

extend D impl Numbered {
    static fn make(n: i32) -> Self {
        return D(n)
    }

    fn nums(const self) -> [const i32;] {
        return self.b
    }
}

/// `like` gives `T` to infer.
fn <T impl Numbered> generic(const like: T) -> i32 {
    var x = 0
    for var i = len(f"{view(T::make(1).nums(), n(3))[0]}"); i < 3; ++i {
        say("b ")
        x += i
    }

    return x
}

fn main() -> i32 {
    var r = 0
    var x = 0
    for var i = len(f"{view(D(1).all(), n(3))[0]}"); i < 3; ++i {
        say("b ")
        x += i
    }

    r += ck("n3 ~1 b b ", x, 3, 1)
    x = 0
    for var i = len(f"{g(D(1)) + g(D(2))}"); i < 3; ++i {
        say("b ")
        x += i
    }

    r += ck("g1 g2 ~2 ~1 b b ", x, 3, 2)
    x = 0
    for var q: string = f"{view(D(4).all(), n(3))[0]}"; q.size() < 3; q.push_str("4") {
        say("b ")
        x += if (q.starts_with("4")) => 1 else => 100
    }

    r += ck("n3 ~4 b b ", x, 2, 3)
    x = 0
    for var i = plus(D(2).all(), len(f"{view(D(1).all(), n(3))[0]}")); i < 5; ++i {
        say("b ")
        x += i
    }

    r += ck("n3 ~1 b b ~2 ", x, 7, 4)
    x = 0
    for var i = (fn () -> i32 {
        var k = head(view(D(1).all(), n(3)), n(2))
        say("k ")
        return k
    })(); i < 3; ++i {
        say("b ")
        x += i
    }

    r += ck("n3 n2 ~1 k b b ", x, 3, 5)
    {
        var d = D(9)
        x = generic(d) + generic<D>(d)
        say("| ")
    }

    r += ck("n3 ~1 b b n3 ~1 b b | ~9 ", x, 6, 6)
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
