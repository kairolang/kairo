// A `T?` has its value's lifecycle (moves.mdx, "Copy or move"): over a
// move-only T a type that holds one is move-only, it is not trivially copied or
// destroyed, and a read after the move is refused. A nullable pointer and a
// nullable of a trivial type still copy.

class Tr {
    pub var id: i32
    pub fn Tr(self, id: i32) { self.id = id }
    @move pub fn Tr(self, other: Self) {
        self.id  = other.id
        other.id = -1
    }
    pub fn op finally(self) { self.id = -1 }
}

enum E { A { a: Tr? }, None }
enum P { A { a: (*Tr)?, n: i32? }, None }
struct S { var a: Tr? = null }

fn use_e(const e: E) { }
fn use_s(const s: S) { }
fn use_t(const t: (Tr?, i32)) { }
fn use_p(const p: P) { }

fn held(e: E, s: S, t: (Tr?, i32), p: P) {
    var e2 = e
    use_e(e)
    var s2 = s
    use_s(s)
    var t2 = t
    use_t(t)
    var p2 = p
    use_p(p)
}

fn facts() {
    eval if is_trivially_copyable!(Tr?) || is_trivially_destructible!(Tr?) {
        var wrong: i32 = "Tr? is not trivial"
    }

    eval if !is_trivially_copyable!(i32?) || !is_trivially_destructible!((*Tr)?) {
        var wrong: i32 = "i32? and (*Tr)? are trivial"
    }
}

fn ends() {
    var x: Tr? = Tr(1)
    x.finally()
}

fn main() -> i32 { return 0 }

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not=": error" --implicit-check-not="SC305W"
// CHECK: nullable_lifecycle.k:27:11: error [SC052E]
// CHECK: nullable_lifecycle.k:29:11: error [SC052E]
// CHECK: nullable_lifecycle.k:31:11: error [SC052E]
