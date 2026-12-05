// Returning an `@inout` parameter of a MOVE type moves it out of the
// caller's object: the argument is moved-from after the call, on the
// outcome that returned it, until it is assigned again. A copy type is
// copied out and the argument stays whole.

class Task {
    pub var id: i32 = 0
    fn Task(self, id: i32) { self.id = id }
    @move fn Task(self, other: Self) { self.id = other.id; other.id = 0 }
}

class Cp {
    pub var id: i32 = 0
    fn Cp(self, id: i32) { self.id = id }
}

fn take(@inout v: Task) -> Task { return v }
fn take_cp(@inout c: Cp) -> Cp { return c }
fn take_if(@inout v: Task, b: bool) -> Task? {
    if b { return v }
    return null
}
fn pass_on(@inout v: Task) -> Task { return take(&v) }

fn read_after() -> i32 {
    var t = Task(1)
    var r = take(&t)
    return t.id + r.id
}

fn assigned_again() -> i32 {
    var t = Task(1)
    var r = take(&t)
    t = Task(2)
    return t.id + r.id
}

fn copy_type() -> i32 {
    var c = Cp(1)
    var r = take_cp(&c)
    return c.id + r.id
}

fn on_null(b: bool) -> i32 {
    var t = Task(1)
    if take_if(&t, b) == null {
        return t.id
    }
    return t.id
}

fn through_callee() -> i32 {
    var t = Task(1)
    var r = pass_on(&t)
    return t.id + r.id
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: inout_return_moves.k:28:12: error [SC052E]: 't' is used after being moved
// CHECK: inout_return_moves.k:27:13: note [I900N]: 't' was moved here, by the call to 'take'
// CHECK: inout_return_moves.k:17:42: note [I900N]: it is moved here, and not assigned again before the body returns
// CHECK: inout_return_moves.k:49:12: error [SC052E]: 't' is used after being moved
// CHECK: inout_return_moves.k:46:8: note [I900N]: 't' was moved here, by the call to 'take_if', when it does not return null
// CHECK: inout_return_moves.k:55:12: error [SC052E]: 't' is used after being moved
// CHECK: inout_return_moves.k:54:13: note [I900N]: 't' was moved here, by the call to 'pass_on'
