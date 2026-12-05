// A whole assignment inside a `finally { }` block to a local that
// `finally()` may have ended on a path reaching the block is not supported
// yet (SC116E): the new value would have to be built in place, and the
// block reaches the local only through a pointer to its object. One the
// block's exit finds alive is an ordinary assignment, and so is one after a
// move of the local, on the moved-from object
// (codegen/lifecycle/finally_join_remake.k runs that).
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

fn ended_before() {
    var r = Res(1)
    r.finally()
    finally { r = Res(2) }
}

fn maybe_ended_after(c: bool) {
    var r = Res(3)
    finally { r = Res(4) }
    if c { r.finally() }
}

fn moved_before() {
    var r = Res(5)
    take(r)
    finally { r = Res(6) }
}

fn alive() {
    var r = Res(7)
    finally { r = Res(8) }
}

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="warning ["
// CHECK: finally_block_remake_errors.k:23:15: error [SC116E]: assigning 'r' after finally() ended it: an assignment inside a 'finally' block that builds the local again is not supported yet
// CHECK: finally_block_remake_errors.k:22:5: note [I900N]: 'r' was finalized here, on a path that reaches the 'finally' block
// CHECK: finally_block_remake_errors.k:28:15: error [SC116E]: assigning 'r' after finally() ended it: an assignment inside a 'finally' block that builds the local again is not supported yet
// CHECK: finally_block_remake_errors.k:29:12: note [I900N]: 'r' was finalized here, on a path that reaches the 'finally' block
