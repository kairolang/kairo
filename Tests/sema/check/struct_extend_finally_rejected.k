// A destructor added to a struct through `extend` is refused with the
// struct rule (S110E), not with the advice to move it into the body, which
// refuses it too. A class's `op finally` in an extension keeps SC055E: a
// class declares it in its body. (A union takes no `extend` at all.)

struct Point { var x: i32 }

extend Point {
    fn op finally(self) { }
}

class Handle { pub var fd: i32 = 0 }

extend Handle {
    fn op finally(self) { }
}

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: struct_extend_finally_rejected.k:9:5: error [S110E]: a struct cannot declare a destructor ('op finally'); a struct runs no code of its own when it is copied, moved or destroyed
// CHECK: struct_extend_finally_rejected.k:15:5: error [SC055E]: 'op finally' cannot be declared in an extension
