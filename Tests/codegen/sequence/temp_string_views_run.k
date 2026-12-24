// A temporary `string` lives to the end of the statement that makes it, so a
// part of it read later in the statement still holds its text: `mk()[0..24] +
// other()`, `head(mk().view(), n())`. In a `match` it lives to the end of the
// match, in a `for` header until the loop ends. Every shape reads the part
// after a call that allocates, which takes the bytes of a string that ended
// too early and writes over them.

import std::io::println

var bad: i32 = 0

fn mk(c: char = 'A') -> string {
    var s = string()
    for var i = 0; i < 40; ++i {
        s.push(c)
    }

    return s
}

/// Allocates every free block of the sizes `mk` uses and writes over it.
fn n(k: i32) -> i32 {
    var all: [string]
    for var i = 0; i < 400; ++i {
        all.push(mk('Z'))
    }

    return k + (all.size() - 400) as i32
}

fn other() -> string {
    n(0)
    return "!"
}

fn opt(some: bool) -> string? {
    if some {
        return mk('Q')
    }

    return null
}

fn some() -> string? {
    return mk()
}

struct Refused { var n: i32 }

fn may(k: i32) panic(Refused) -> string {
    if k > 5 {
        panic Refused { n: k }
    }

    return mk()
}

/// How many leading bytes of `a` are `A`, and `k`.
fn count(const a: string, k: i32) -> i32 {
    var r = 0
    for var i: usize = 0; i < a.size(); ++i {
        if a.data()[i] == ('A' as u8) {
            r += 1
        }
    }

    return r + k
}

fn head(a: string, k: i32) -> i32 {
    return count(a, k)
}

fn both(a: string, b: string) -> i32 {
    n(0)
    return count(a, 0) * 100 + count(b, 0)
}

fn dflt(a: string, k: i32 = n(1)) -> i32 {
    return count(a, k)
}

class Host {
    var k: i32 = 0
    fn Host(self) = default
    fn head(const self, a: string, k: i32) -> i32 {
        return count(a, k)
    }
}

class Kept {
    var r: i32
    fn Kept(self, a: string, k: i32) {
        self.r = count(a, k)
    }
}

class Derived derives Kept {
    var own: i32
    fn Derived(self) {
        Kept::Kept(self, mk()[0..24], 1)
        self.own = head(mk()[0..24], n(1))
    }
}

/// The payload of a panic holds the length and the leading `A`s it read.
struct Told { var n: i32 }

enum Pay {
    Both { a: i32, b: i32 },
    None
}

struct Fields {
    var a: i32 = head(mk()[0..24], n(1))
    var b: i32 = 0
}

fn ck(what: string, got: i32, want: i32) {
    if got != want {
        println(f"{what}: got {got}, want {want}")
        bad += 1
    }
}

var global: i32 = head(mk()[0..24], n(1))

fn calls() {
    ck("free call", head(mk()[0..24], n(1)), 25)
    ck("method", Host().head(mk()[0..24], n(1)), 25)
    ck("constructor", Kept(mk()[0..24], n(1)).r, 25)
    var f: fn(string, i32) -> i32 = head
    ck("fn value", f(mk()[0..24], n(1)), 25)
    ck("named", head(k: n(1), a: mk()[0..24]), 25)
    ck("named, in order", head(a: mk()[0..24], k: n(1)), 25)
    ck("default", dflt(mk()[0..24]), 25)
    ck("two views", both(mk()[0..24], mk()[0..7]), 2407)
}

fn kinds() {
    ck("view", head(mk().view(), n(1)), 41)
    ck("trim", head(mk().trim(), n(1)), 41)
    ck("trim of a range", head(mk()[2..30].trim(), n(1)), 29)
    ck("sum", head((mk() + mk()).trim(), n(1)), 81)
    ck("bytes", (if (*mk().data() == 'A' as u8) => 1 else => 0) + n(1), 2)
}

fn operators() {
    ck("plus", count(mk()[0..24] + other(), 0), 24)
    ck("equal", (if (mk()[0..24] == mk()[0..24]) => 1 else => 0) + n(0), 1)
    ck("and", if (n(1) == 1 && head(mk()[0..24], n(1)) == 25) => 1 else => 0, 1)
    ck("or", if (n(1) == 0 || head(mk()[0..24], n(1)) == 25) => 1 else => 0, 1)
    ck("divided", head(mk()[0..24], n(1)) / n(5), 5)
}

fn arms() {
    ck("?? taken", head(opt(false) ?? mk()[0..24], n(1)), 25)
    ck("?? not taken", head(opt(true) ?? mk()[0..24], n(1)), 1)
    ck("if arm", head(if n(1) == 1 => mk()[0..24] else => "", n(1)), 25)
    ck("?? on a nullable", head(some() ?? "", n(1)), 41)
    ck("unwrap", head(unwrap!(some()).trim(), n(1)), 41)
    var t = head(
        match n(1) { case 1 => mk()[0..24]  default => mk()[0..2] },
        n(1),
    )

    ck("match arm", t, 25)
}

fn tries() {
    ck("try", head(try may(1).trim() catch => "", n(1)), 41)
    ck("try left", head(try may(9).trim() catch => mk()[0..3], n(1)), 4)
    ck("try part", head(try may(1)[0..24] catch => "", n(1)), 25)
    ck("try part left", head(try may(9)[0..24] catch => mk().trim()[0..24], n(1)), 25)
    ck("try in an arm", head(try may(9) catch => try may(8) catch => mk()[0..24], n(1)), 25)
}

fn texts() {
    var s = f"{mk()[0..24]}{n(1)}"
    ck("hole", count(s, 0), 24)
    ck("hole in a call", head(f"{mk().trim()}{n(1)}", n(1)), 41)
}

fn headers() {
    if head(mk()[0..24], n(1)) == 25 {
        ck("if", 1, 1)
    } else {
        ck("if", 0, 1)
    }

    var turns = 0
    while head(mk()[0..24], n(1)) == 25 && turns < 2 {
        turns += 1
    }

    ck("while", turns, 2)

    var hit = 0
    match mk()[0..24] {
        case var v {
            n(0)
            hit = count(v, 0)
        }
    }

    ck("match", hit, 24)
    match some() {
        case null { hit = -1 }
        case var v {
            n(0)
            hit = count(v, 0)
        }
    }

    ck("match on a nullable", hit, 40)

    var seen = 0
    for c in mk()[0..24] {
        n(0)
        seen += if (c == 'A') => 1 else => 0
    }

    ck("for", seen, 24)
    for var i = head(mk()[0..24], n(1)); i > 24; --i {
        seen = i
    }

    ck("C-style for", seen, 25)
}

fn give() -> i32 {
    return head(mk()[0..24], n(1))
}

fn chained() {
    ck("?.", head(some()?.trim() ?? "", n(1)), 41)
    ck("?. on null", head(opt(false)?.trim() ?? "", n(1)), 1)
}

/// `like` gives `T` to infer.
fn <T> body(const like: [T], a: i32) -> i32 {
    var x = head(mk().trim(), n(a))
    x += head(mk()[0..24], n(like.size() as i32))
    return x
}

fn generics() {
    var some: [i64] = [7]
    ck("generic body", body(some, 1), 66)
    ck("generic body, written", body<i64>(some, 1), 66)
}

fn refuse(k: i32) panic(Refused) -> i32 {
    n(0)
    if k > 5 {
        panic Refused { n: k }
    }

    return k
}

fn between(k: i32) panic(Refused) -> i32 {
    return head(mk()[0..24], refuse(k)) + count(mk().trim(), refuse(k + 1))
}

fn tell() panic(Told) {
    panic Told { n: head(mk()[0..24], n(1)) }
}

fn panics() {
    var x = 0
    try {
        x = between(1)
    } catch {
        x = -1
    }

    ck("a call that may panic", x, 67)
    try {
        x = between(5)
    } catch e: Refused {
        x = -e.n
    }

    ck("a call that panics", x, -6)
    try {
        tell()
    } catch e: Told {
        x = e.n
    }

    ck("panic payload", x, 25)
}

fn payloads() {
    var p = Pay::Both { b: head(mk()[0..7], n(1)), a: head(mk().trim(), n(1)) }
    var x = 0
    match p {
        case .Both(var a, var b) {
            x = a * 100 + b
        }
        default { }
    }

    ck("enum payload", x, 4108)
}

/// The exit is taken after the view is made and before it is read, or not
/// at all.
fn leaves(k: i32) -> i32 {
    return head(mk().trim(), ({ if k == 0 { return n(9) }; n(1) }))
}

fn exits() {
    ck("return in the middle", leaves(0) * 100 + leaves(1), 941)
    var seen = 0
    for var i = 0; i < 4; ++i {
        seen += head(
            mk()[0..24],
            ({ if i == 1 { continue }; if i == 3 { break }; n(1) }),
        )
    }

    ck("break and continue in the middle", seen, 50)
}

fn places() {
    ck("return", give(), 25)
    static kept: i32 = head(mk()[0..24], n(1))
    ck("static", kept, 25)
    ck("global", global, 25)
    ck("field default", Fields{}.a, 25)
    ck("field value", Fields { b: head(mk()[0..24], n(1)) }.b, 25)
    var d = Derived()
    ck("base", d.r, 25)
    ck("field of a constructor", d.own, 25)
    var xs: [i32; 2] = [head(mk()[0..24], n(1)), head(mk()[0..7], n(1))]
    ck("array element", xs[0] * 100 + xs[1], 2508)
    var ys: [i32] = [head(mk()[0..24], n(1)), head(mk()[0..7], n(1))]
    ck("vector element", ys[0] * 100 + ys[1], 2508)
    var zs = (head(mk()[0..24], n(1)), head(mk()[0..7], n(1)))
    ck("tuple element", zs.0 * 100 + zs.1, 2508)
    xs[head(mk()[0..1], n(0))] += head(mk()[0..24], n(1))
    ck("subscript", xs[1], 33)
    var g = fn () -> i32 { return head(mk()[0..24], n(1)) }
    ck("closure", g(), 25)
}

fn main() -> i32 {
    calls()
    kinds()
    operators()
    arms()
    tries()
    texts()
    chained()
    generics()
    panics()
    payloads()
    exits()
    headers()
    places()
    assert head(mk().trim(), n(1)) == 41, "the view ended early"
    return bad
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -w -O0 -o %t.exe --cache-dir %t.d
// RUN: %t.exe
// RUN: rm -f %t.exe
// RUN: %kairo %s -w -O2 -o %t.exe --cache-dir %t.d
// RUN: %t.exe
