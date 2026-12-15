// A record temporary passed to a `const` parameter in a `for` header, ahead
// of an argument with an effect, is one object: it lives until the loop
// ends and is destroyed once. Moved into a second local it would be two,
// each with its destructor.

import std::io::println

var drops: i32 = 0

class Tok {
    pub var xs: [i32]
    pub var n:  i32   = 0

    fn Tok(self, a: i32) {
        self.xs = [a, a + 1]
        self.n  = a
    }

    fn op finally(self) {
        drops += 1
        self.n = -100
    }
}

fn make(a: i32) -> Tok {
    return Tok(a)
}

fn step() -> i32 {
    return 1
}

fn items(const t: Tok, k: i32) -> *const [i32] {
    return &t.xs
}

fn gen(const t: Tok, k: i32) -> yield i32 {
    yield t.n
    yield t.n + k
}

fn ck(got: i32, inside: i32, code: i32) -> i32 {
    var bad = got != 7 || inside != 0 || drops != 1
    if bad {
        println(
            f"case {code}: sum {got}, dropped inside {inside}, drops {drops}",
        )
    }

    drops = 0
    return bad as i32
}

fn main() -> i32 {
    var r      = 0
    var sum    = 0
    var inside = 0
    for x in *items(make(3), step()) {
        sum += x
        inside += drops
    }

    r += ck(sum, inside, 1)
    sum    = 0
    inside = 0
    for x in gen(make(3), step()) {
        sum += x
        inside += drops
    }

    r += ck(sum, inside, 2)
    return r
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -w -O0 -o %t.exe
// RUN: %t.exe
// RUN: rm -f %t.exe
// RUN: %kairo %s -w -O2 -o %t.exe
// RUN: %t.exe
