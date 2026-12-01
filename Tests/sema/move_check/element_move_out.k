// Moving a move-only element out of an array leaves the whole array
// moved-from, so the same index (or any other) cannot be moved twice. A
// vector or map element has no implicit move: its plain subscript is the
// read form, a const place, and a by-value transfer out of it is SC182E.
// `std::move(v[i])` is the hand-off (moves.mdx, Moving a part).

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

fn eat(t: Tok) -> i32 {
    return t.id
}

fn array_same_index_twice() -> i32 {
    var b: [Tok; 2] = [Tok(1), Tok(2)]
    var x           = b[1]
    var y           = b[1]
    // DIAG: element_move_out.k:[[@LINE-1]]:23: error [SC052E]: 'b' is used after 'b[1]' was moved out of it
    // DIAG: element_move_out.k:[[@LINE-3]]:{{[0-9]+}}: note [{{[A-Z0-9]+}}]: 'b[1]' was moved here, into 'x'
    return x.id + y.id
}

fn array_other_index() -> i32 {
    var b: [Tok; 2] = [Tok(1), Tok(2)]
    var y           = b[0]
    return b[1].id + y.id
    // DIAG: element_move_out.k:[[@LINE-1]]:12: error [SC052E]: 'b' is used after 'b[0]' was moved out of it
    // DIAG: element_move_out.k:[[@LINE-3]]:{{[0-9]+}}: note [{{[A-Z0-9]+}}]: 'b[0]' was moved here, into 'y'
}

fn vector_plain_into_local() -> i32 {
    var v: [Tok] = [Tok(1), Tok(2)]
    var y        = v[0]
    // DIAG: element_move_out.k:[[@LINE-1]]:20: error [SC182E]: cannot copy a value of type 'Tok': it declares a move constructor and no copy constructor
    // DIAG: element_move_out.k:[[@LINE-2]]:20: note [{{[A-Z0-9]+}}]: 'v[0]' is const, so the transfer into 'y' cannot move it, and moving is the only transfer its type has
    return y.id
}

fn vector_plain_into_by_value() -> i32 {
    var v: [Tok] = [Tok(1), Tok(2)]
    return eat(v[1])
    // DIAG: element_move_out.k:[[@LINE-1]]:16: error [SC182E]: cannot copy a value of type 'Tok': it declares a move constructor and no copy constructor
    // DIAG: element_move_out.k:[[@LINE-2]]:16: note [{{[A-Z0-9]+}}]: 'v[1]' is const, so the transfer into a by-value parameter cannot move it, and moving is the only transfer its type has
}

fn vector_hand_off_same_index_twice() -> i32 {
    var v: [Tok] = [Tok(1), Tok(2)]
    var x        = std::move(v[1])
    var y        = std::move(v[1])
    // DIAG: element_move_out.k:[[@LINE-1]]:30: error [SC052E]: 'v' is used after 'v[1]' was moved out of it
    // DIAG: element_move_out.k:[[@LINE-3]]:{{[0-9]+}}: note [{{[A-Z0-9]+}}]: 'v[1]' was moved here, into a '@move' parameter
    return x.id + y.id
}

// Accepted: a field read, the explicit hand-off, and a new vector after a
// move.
fn array_field_read() -> i32 {
    var b: [Tok; 2] = [Tok(1), Tok(2)]
    var n           = b[0].id
    return b[1].id + n
}

fn vector_hand_off() -> i32 {
    var v: [Tok] = [Tok(1), Tok(2)]
    var x        = std::move(v[1])
    v = [Tok(5)]
    return v[0].id + x.id
}

fn vector_field_read() -> i32 {
    var v: [Tok] = [Tok(1), Tok(2)]
    return v[0].id + v[1].id
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not="error [" --implicit-check-not="warning ["
