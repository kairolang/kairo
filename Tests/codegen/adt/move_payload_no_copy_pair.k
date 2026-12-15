// An ADT with a MOVE payload gets its move pair and no defaulted copy pair:
// a defaulted copy over a move-only payload is implicitly deleted, which
// the backend warns about (C240W). The value moves; it never copies.

class Tok {
    pub var n: i64
    fn Tok(self, n: i64) {
        self.n = n
    }

    @move fn Tok(self, other: Self) = default
}

// Held has a niche (the tag has spare values); Pair has two payload
// variants and no dataless one.
enum Held { Empty { v: i64 }, Owned { t: Tok } }
enum Pair { L { t: Tok }, R { t: Tok } }

fn take(h: Held) -> i64 {
    match h {
        case .Owned(const t) {
            return t.n
        } case .Empty(const v) {
            return v
        }
    }
}

fn pick(p: Pair) -> i64 {
    match p {
        case .L(const t) {
            return t.n
        } case .R(const t) {
            return 10 * t.n
        }
    }
}

fn main() -> i32 {
    var h = Held::Owned { t: Tok(7) }
    var g = h
    if take(g) != 7 {
        return 1
    }

    var p = Pair::R { t: Tok(3) }
    var q = p
    if pick(q) != 30 {
        return 2
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: { %kairo %s -o %t.exe 2>&1 || true; } | %FileCheck %s --check-prefix=BUILD --allow-empty
// BUILD-NOT: C240W
// BUILD-NOT: error
// RUN: %t.exe
