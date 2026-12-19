// A method or a function that keeps a borrow of its receiver, or of an
// argument it takes by reference, in a static leaves it there past the
// call: a local passed to it dangles once its block ends, unless it is used
// again before then, which may take it back out, or its type has a
// destructor, which may. A temporary dangles at once.

static keep:   *S?     = &null
static keep_g: *Guard? = &null

class S {
    var n: i32 = 1

    fn reg(self) {
        keep = &self
    }

    fn reg_via(self) {
        self.reg()
    }

    fn unreg(self) {
        keep = &null
    }
}

class Guard {
    var n: i32 = 1

    fn Guard(self) { }

    @move fn Guard(self, other: Self) = default

    fn arm(self) {
        keep_g = &self
    }

    fn op finally(self) {
        keep_g = &null
    }
}

fn reg_inout(@inout s: S) {
    keep = &s
}

fn local_receiver() {
    var s = S()
    s.reg()
}

fn through_method() {
    var s = S()
    s.reg_via()
}

fn inout_arg() {
    var s = S()
    reg_inout(&s)
}

fn temporary() {
    S().reg()
}

fn ok_used_again() {
    var s = S()
    s.reg()
    s.unreg()
}

fn ok_destructor() {
    var g = Guard()
    g.arm()
}

fn ok_callers(@inout s: S) {
    s.reg()
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: object_kept_in_static.k:48:5: error [SC484E]: a reference that borrows 's' is stored by 'reg' past the call, but 's' is destroyed at the end of its block
// CHECK-NEXT: object_kept_in_static.k:48:5: note [I900N]: the reference borrows 's' here
// CHECK: object_kept_in_static.k:53:5: error [SC484E]: a reference that borrows 's' is stored by 'reg_via' past the call, but 's' is destroyed at the end of its block
// CHECK: object_kept_in_static.k:58:16: error [SC484E]: a reference that borrows 's' is stored by 'reg_inout' past the call, but 's' is destroyed at the end of its block
// CHECK: object_kept_in_static.k:62:5: error [SC484E]: a reference that borrows a temporary is stored by 'reg' past the call, but the temporary is destroyed at the end of the statement
