// A store into a part of moved-from storage uses the moved-from value: only
// a whole new value makes it usable again. `a.id = 4` after `var b = a`, a
// tuple element written after the tuple moved, a field of a moved field and a
// field written after a move on one path only are SC052E, with the note at
// the move. A field write after the whole local is assigned again, a field
// of a live local, and a field beside a moved one are accepted.

class Tok {
    pub var id: i32 = 0
    fn Tok(self, id: i32) { self.id = id }
    @move fn Tok(self, other: Self) { self.id = other.id; other.id = 0 }
}

class Pair {
    pub var a: Tok
    pub var b: Tok
    fn Pair(self) { self.a = Tok(1); self.b = Tok(2) }
}

fn field_after_move() -> i32 {
    var a = Tok(1)
    var b = a
    a.id = 4
    return b.id
}

fn tuple_element_after_move() -> i32 {
    var t = (Tok(1), 2)
    var u = t
    t.1 = 5
    return u.1
}

fn field_of_moved_field() -> i32 {
    var p = Pair()
    var x = p.a
    p.a.id = 3
    return x.id
}

fn field_after_maybe_move(c: bool) -> i32 {
    var a = Tok(1)
    if c {
        var b = a
    }

    a.id = 4
    return 0
}

fn field_after_reassign() -> i32 {
    var a = Tok(1)
    var b = a
    a = Tok(2)
    a.id = 4
    return a.id + b.id
}

fn field_of_live_local() -> i32 {
    var a = Tok(1)
    a.id = 4
    return a.id
}

fn field_beside_moved_field() -> i32 {
    var p = Pair()
    var x = p.a
    p.b.id = 3
    p.a = Tok(4)
    return x.id + p.a.id + p.b.id
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: field_write_after_move.k:23:5: error [SC052E]: 'a' is used after being moved
// CHECK: field_write_after_move.k:22:13: note [I900N]: 'a' was moved here, into 'b'
// CHECK: field_write_after_move.k:30:5: error [SC052E]: 't' is used after being moved
// CHECK: field_write_after_move.k:29:13: note [I900N]: 't' was moved here, into 'u'
// CHECK: field_write_after_move.k:37:5: error [SC052E]: 'p.a' is used after being moved
// CHECK: field_write_after_move.k:36:13: note [I900N]: 'p.a' was moved here, into 'x'
// CHECK: field_write_after_move.k:47:5: error [SC052E]: 'a' is used after being moved
// CHECK: field_write_after_move.k:44:17: note [I900N]: 'a' was moved here, into 'b'
