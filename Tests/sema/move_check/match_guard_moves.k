// A `where` guard runs after its case's pattern matches, and a guard that
// fails falls through to the later cases whose pattern can match the same
// value. A guard that passes a MOVE value by value moves it whether it holds
// or not: the guard's own arm, a later guard on an overlapping pattern and the
// default arm see the value moved-from (SC052E, with a note at the guard). A
// guard that only reads the value, or passes a COPY value, leaves it usable.

class Tok {
    pub var id: i32 = 0
    fn Tok(self, id: i32) { self.id = id }
    @move fn Tok(self, other: Self) { self.id = other.id; other.id = 0 }
}

fn take_true(t: Tok) -> bool { return true }

fn peek(const t: Tok) -> bool { return t.id == 1 }

fn take_copy(n: i32) -> bool { return n == 1 }

fn later_guard(v: i32) -> i32 {
    var a = Tok(1)
    match v {
        case 1 where take_true(a) { return 1 }
        case 1 where a.id == 2 { return 2 }
        default { return 3 }
    }
}

fn default_arm(v: i32) -> i32 {
    var a = Tok(1)
    match v {
        case 1 where take_true(a) { return 1 }
        default { return a.id }
    }
}

fn own_arm(v: i32) -> i32 {
    var a = Tok(1)
    match v {
        case 1 where take_true(a) { return a.id }
        default { return 3 }
    }
}

fn reading_guard(v: i32) -> i32 {
    var a = Tok(1)
    match v {
        case 1 where peek(a) { return a.id }
        case 2 where a.id == 2 { return a.id }
        default { return a.id }
    }
}

fn copy_guard(v: i32) -> i32 {
    var n = 1
    match v {
        case 1 where take_copy(n) { return n }
        default { return n }
    }
}

fn unguarded_arm_moves(v: i32) -> i32 {
    var a = Tok(1)
    match v {
        case 1 { take_true(a); return 1 }
        default { return a.id }
    }
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK:      match_guard_moves.k:24:22: error [SC052E]: 'a' is used after being moved
// CHECK-NEXT: match_guard_moves.k:23:32: note [I900N]: 'a' was moved here
// CHECK:      match_guard_moves.k:33:26: error [SC052E]: 'a' is used after being moved
// CHECK-NEXT: match_guard_moves.k:32:32: note [I900N]: 'a' was moved here
// CHECK:      match_guard_moves.k:40:44: error [SC052E]: 'a' is used after being moved
// CHECK-NEXT: match_guard_moves.k:40:32: note [I900N]: 'a' was moved here
