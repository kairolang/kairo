// `std::move(x[i])` hands an element to a `@move` parameter, which takes the
// place form of a split subscript on a mutable container: moving the
// element out writes the container, which is moved-from until it is
// assigned again. On a const container only the read form exists, and the
// hand-off is SC301E.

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

// The place form of a map's subscript makes a missing value.
extend Tok impl Default {
    static fn make_default() -> Tok = Tok(0)
}

fn take(@move t: Tok) -> i32 {
    return t.id
}

fn std_move_then_use() -> i32 {
    var v: [Tok] = [Tok(1), Tok(2)]
    var r        = take(std::move(v[0]))
    return v[1].id + r
    // DIAG: element_move_param.k:[[@LINE-1]]:12: error [SC052E]: 'v' is used after 'v[0]' was moved out of it
    // DIAG: element_move_param.k:[[@LINE-3]]:{{[0-9]+}}: note [{{[A-Z0-9]+}}]: 'v[0]' was moved here, into a '@move' parameter
}

fn nested_element_then_use(v: [[Tok]]) -> i32 {
    var t = std::move(v[0][1])
    return v[1][0].id + t.id
    // DIAG: element_move_param.k:[[@LINE-1]]:12: error [SC052E]: 'v' is used after 'v[0][1]' was moved out of it
    // DIAG: element_move_param.k:[[@LINE-3]]:{{[0-9]+}}: note [{{[A-Z0-9]+}}]: 'v[0][1]' was moved here, into a '@move' parameter
}

fn map_value_twice() -> i32 {
    var m: {i32: Tok} = {}
    var a             = std::move(m[1])
    var b             = std::move(m[1])
    // DIAG: element_move_param.k:[[@LINE-1]]:35: error [SC052E]: 'm' is used after 'm[1]' was moved out of it
    // DIAG: element_move_param.k:[[@LINE-3]]:{{[0-9]+}}: note [{{[A-Z0-9]+}}]: 'm[1]' was moved here, into a '@move' parameter
    return a.id + b.id
}

fn const_container(const v: [Tok]) -> i32 {
    var t = std::move(v[0])
    // DIAG: element_move_param.k:[[@LINE-1]]:23: error [SC301E]: 'v[0]' is const, so it cannot be passed to a '@move' parameter, which leaves its argument moved-from
    return t.id
}

// Accepted: each hand-off on a mutable container, with the container
// assigned again before its next use.
fn hand_offs() -> i32 {
    var v: [Tok] = [Tok(1), Tok(2)]
    var a        = std::move(v[0])
    v = [Tok(3)]
    var b = take(std::move(v[0]))
    v = [Tok(6)]
    var m: {i32: Tok} = {}
    m[1] = Tok(7)
    var e = std::move(m[1])
    return a.id + b + e.id + v[0].id
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not="error [" --implicit-check-not="warning ["
