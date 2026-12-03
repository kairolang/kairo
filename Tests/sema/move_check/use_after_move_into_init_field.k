// A whole local moved into a struct literal's field or an enum variant's
// payload field is moved-from: a later use is SC052E, with the note naming
// the field. A COPY local copied into a field stays usable, and a MOVE
// local not used after the move is accepted.

class Tok {
    var n: i32 = 0
    fn Tok(self) { }
    fn Tok(self, n: i32) { self.n = n }
    @move fn Tok(self, other: Self) = default
    fn op finally(self) { }
}

class Cp {
    var n: i32 = 0
    fn Cp(self) { }
    @copy fn Cp(self, other: Self) { self.n = other.n }
}

struct S { var t: Tok }
struct C { var c: Cp }
enum Held { Empty, Owned { t: Tok } }

fn take(t: Tok) { }
fn look(c: Cp) { }

fn struct_then_use() {
    var tok = Tok(1)
    var s = S { t: tok }
    take(tok)
}

fn variant_then_use() {
    var tok = Tok(2)
    var h = Held::Owned { t: tok }
    take(tok)
}

fn copy_then_use() {
    var c = Cp()
    var s = C { c: c }
    look(c)
}

fn moved_once() -> i32 {
    var tok = Tok(3)
    var s = S { t: tok }
    var h = Held::Owned { t: Tok(4) }
    return s.t.n
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s
// CHECK-NOT: error
// CHECK: use_after_move_into_init_field.k:30:10: error [SC052E]: 'tok' is used after being moved
// CHECK-NEXT: use_after_move_into_init_field.k:29:20: note [I900N]: 'tok' was moved here, into the field 't'
// CHECK-NOT: error
// CHECK: use_after_move_into_init_field.k:36:10: error [SC052E]: 'tok' is used after being moved
// CHECK-NEXT: use_after_move_into_init_field.k:35:30: note [I900N]: 'tok' was moved here, into the field 't'
// CHECK-NOT: error
