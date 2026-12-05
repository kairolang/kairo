// After a join of a path that moved a local and one that ended it with
// `finally()`, the storage may hold no object: a use there is SC303E and a
// second `finally()` SC304E, both pointing at the `finally()`, whichever
// branch moved it. A whole assignment builds a new value there and the
// local is usable again (classes-lifecycle.mdx, Running cleanup early).
class Res {
    var id: i32 = 0
    fn Res(self, id: i32) { self.id = id }
    @move fn Res(self, other: Self) {
        self.id  = other.id
        other.id = 0
    }
    fn op finally(self) { }
}

fn take(r: Res) { }

fn read_move_first(c: bool) -> i32 {
    var r = Res(1)
    if c { take(r) } else { r.finally() }
    return r.id
}

fn read_finally_first(c: bool) -> i32 {
    var r = Res(2)
    if c { r.finally() } else { take(r) }
    return r.id
}

fn finally_again(c: bool) {
    var r = Res(3)
    if c { take(r) } else { r.finally() }
    r.finally()
}

fn rebuilt(c: bool) -> i32 {
    var r = Res(4)
    if c { take(r) } else { r.finally() }
    r = Res(5)
    return r.id
}

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="warning ["
// CHECK: finally_join_errors.k:21:12: error [SC303E]: use of finalized value 'r'
// CHECK: finally_join_errors.k:20:29: note [SC303N]: 'r' was finalized here; its destructor has run
// CHECK: finally_join_errors.k:27:12: error [SC303E]: use of finalized value 'r'
// CHECK: finally_join_errors.k:26:12: note [SC303N]: 'r' was finalized here; its destructor has run
// CHECK: finally_join_errors.k:33:5: error [SC304E]: 'r' already finalized
// CHECK: finally_join_errors.k:32:29: note [SC304N]: 'r' was finalized here, on a path that reaches this call
