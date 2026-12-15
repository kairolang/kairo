// A `finally` body is read at every exit in the state of that exit: one that was
// fine at an exit where nothing was moved is refused at a later one, where what
// it reads was moved out, also when a loop comes round to it or a `catch` arm
// leaves with it.

class Tr {
    pub var id: i32
    pub fn Tr(self, id: i32) { self.id = id }
    @move pub fn Tr(self, other: Self) { self.id = other.id }
}

fn look(const t: Tr) { }
fn take(t: Tr) { }
fn risky(x: i32) panic { if x == 3 { panic "three" } }

fn later(c: i32, t: Tr) {
    finally { look(t) }
    if c == 0 { return }
    if c == 1 { return }
    take(t)
    if c == 2 { return }
}

fn looped(n: i32, t: Tr) {
    for i in 0..n {
        finally { look(t) }
        if i == 1 { continue }
        if i == 2 {
            take(t)
            break
        }
    }
}

fn caught(c: i32, t: Tr) {
    finally { look(t) }
    if c == 0 { return }
    try {
        take(t)
        risky(c)
    } catch {
        return
    }
}

// Built again before the exit: nothing to refuse.
fn rebuilt(c: i32, t: Tr) {
    finally { look(t) }
    if c == 0 { return }
    take(t)
    t = Tr(2)
    if c == 1 { return }
}

fn main() -> i32 { return 0 }

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not=": error"
// CHECK: finally_after_clear_exit.k:17:20: error [SC052E]
// CHECK: finally_after_clear_exit.k:26:24: error [SC052E]
// CHECK: finally_after_clear_exit.k:36:20: error [SC052E]
