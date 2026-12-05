// The right operand of `x ?? y` runs only when `x` is null. A move in it
// happens on that path, and the value is moved-from after the `??`
// (moves.mdx: at a join, a value moved on either path counts as moved).
// A read there moves nothing, and a value the type copies is never moved.

class Tok {
    pub var id: i32 = 0
    fn Tok(self, id: i32) { self.id = id }
    @move fn Tok(self, other: Self) { self.id = other.id; other.id = 0 }
}

fn consume(t: Tok) -> Tok { return t }
fn rd(const t: Tok) -> Tok { return Tok(t.id) }

fn call_in_right_operand_moves() -> i32 {
    var a = Tok(1)
    var o: Tok? = null
    var t = o ?? consume(a)
    return a.id + t.id
}

fn read_in_right_operand_is_clean() -> i32 {
    var a = Tok(1)
    var o: Tok? = null
    var t = o ?? rd(a)
    return a.id + t.id
}

fn copy_value_in_right_operand_is_clean() -> i32 {
    var a: i32 = 1
    var o: i32? = null
    var t = o ?? a
    return a + t
}

fn reassigned_after_right_operand_move_is_clean() -> i32 {
    var a = Tok(1)
    var o: Tok? = null
    var t = o ?? a
    a = Tok(2)
    return a.id + t.id
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: coalesce_right_operand_paths.k:19:12: error [SC052E]: 'a' is used after being moved
// CHECK-NEXT: coalesce_right_operand_paths.k:18:26: note [I900N]: 'a' was moved here, into a by-value parameter
