// A `match` expression arm of a move-only type that names a local or a
// by-value parameter moves it into the match's value, as an `if` arm does:
// a later read is SC052E. An arm naming a field or a `const` parameter
// cannot be moved from, and the type has no copy: SC182E.

class Box {
    pub var v: i32
    fn Box(self, v: i32) { self.v = v }
    @move
    fn Box(self, other: Self) = default
}

class Holder {
    pub var b: Box
    fn Holder(self) { self.b = Box(1) }
}

enum Pick { A, B }

fn read_after(p: Pick) -> i32 {
    var a = Box(1)
    var b = Box(2)
    var r = match p {
        case .A => a
        case .B => b
    }
    return r.v + a.v
}

fn field_arm(p: Pick, h: Holder) -> i32 {
    var b = Box(2)
    var r = match p {
        case .A => h.b
        default => b
    }
    return r.v
}

fn const_arm(p: Pick, const c: Box) -> i32 {
    var b = Box(2)
    var r = match p {
        case .A => c
        default => b
    }
    return r.v
}

fn ok(p: Pick, x: Box) -> i32 {
    var b = Box(2)
    var r = match p {
        case .A => x
        default => b
    }
    return r.v
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK:      match_value_arm_moves.k:27:18: error [SC052E]: 'a' is used after being moved
// CHECK-NEXT: match_value_arm_moves.k:24:20: note [I900N]: 'a' was moved here, into the value of the 'match' expression
// CHECK:      match_value_arm_moves.k:33:20: error [SC182E]: cannot copy a value of type 'Box'
// CHECK-NEXT: match_value_arm_moves.k:33:20: note [I900N]: a 'match' expression copies this arm into its value, and moving out of it would leave the place moved-from
// CHECK:      match_value_arm_moves.k:42:20: error [SC182E]: cannot copy a value of type 'Box'
// CHECK-NEXT: match_value_arm_moves.k:42:20: note [I900N]: 'c' is const, so the transfer into the value of the 'match' expression cannot move it
