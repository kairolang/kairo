// Only `std::move(x[i])` hands an element off. A plain `x[i]` passed to a
// user's `@move` parameter, generic or not, reads the element as a by-value
// argument does, and moving from that read is SC301E: the container is not
// left moved-from behind the caller's back.

import std

class Tok {
    pub var id: i32 = 0
    fn Tok(self, id: i32) {
        self.id = id
    }

    @move fn Tok(self, other: Self) {
        self.id  = other.id
        other.id = 0
    }
}

fn take(@move t: Tok) -> i32 {
    return t.id
}

fn <T> keep(@move t: T) -> T {
    return t
}

fn plain_element() -> i32 {
    var v: [Tok] = [Tok(1), Tok(2)]
    // DIAG: element_plain_move_param.k:[[@LINE+1]]:18: error [SC301E]: 'v[0]' is const, so it cannot be passed to a '@move' parameter, which leaves its argument moved-from
    var r = take(v[0])
    return r + v[1].id
}

fn generic_element() -> i32 {
    var v: [Tok] = [Tok(1), Tok(2)]
    // DIAG: element_plain_move_param.k:[[@LINE+1]]:18: error [SC301E]: 'v[1]' is const, so it cannot be passed to a '@move' parameter, which leaves its argument moved-from
    var t = keep(v[1])
    return t.id
}

fn map_value() -> i32 {
    var m: {i32: Tok} = {}
    m[1] = Tok(3)
    // DIAG: element_plain_move_param.k:[[@LINE+1]]:17: error [SC301E]: 'm[1]' is const, so it cannot be passed to a '@move' parameter, which leaves its argument moved-from
    return take(m[1])
}

// Accepted: the hand-off, and a whole local passed to the parameter.
fn hand_off() -> i32 {
    var v: [Tok] = [Tok(4), Tok(5)]
    var a        = take(std::move(v[0]))
    v = [Tok(6)]
    var b = keep(std::move(v[0]))
    var c = Tok(7)
    return a + b.id + take(c)
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not="error ["
