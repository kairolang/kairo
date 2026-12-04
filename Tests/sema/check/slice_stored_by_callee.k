// A slice argument a callee stores past the call (collections.mdx, How
// long a slice literal's storage lives): a slice literal or a temporary
// vector viewed as the slice dies with the statement, so the stored slice
// dangles. The callee stores it to a static, through a pointer parameter,
// into an `@inout` argument or the receiver, directly, through a local or
// through another call; a constructor stores it in the object it builds.
// An error at the argument with a note at the temporary.

var kept: [i32;] = [0]

fn keep(s: [i32;]) { kept = s }

fn keep_via(s: [i32;]) {
    var t = s
    kept = t
}

fn keep_twice(s: [i32;]) { keep(s) }

struct Box {
    pub var s: [i32;]
}

fn put(b: *Box, s: [i32;]) { b->s = s }
fn put_inout(@inout b: Box, s: [i32;]) { b.s = s }

class Holder {
    pub var s: [i32;]
    fn Holder(self, s: [i32;]) { self.s = s }
    fn set(self, s: [i32;]) { self.s = s }
}

fn make_vec() -> [i32] {
    var v: [i32] = [1, 2]
    return v
}

fn main() -> i32 {
    keep([1, 2, 3])
    keep_via([4])
    keep_twice([5])
    var b = Box { s: kept }
    put(&b, [6])
    put_inout(&b, [7])
    keep(make_vec())
    var h = Holder([9])
    h.set([10])
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: slice_stored_by_callee.k:39:10: error [SC001E]: a slice that borrows a temporary is stored by 'keep' past the call, but the temporary is destroyed at the end of the statement
// CHECK-NEXT: slice_stored_by_callee.k:39:10: note [I900N]: the slice borrows this temporary
// CHECK: slice_stored_by_callee.k:40:14: error [SC001E]: a slice that borrows a temporary is stored by 'keep_via' past the call, but the temporary is destroyed at the end of the statement
// CHECK-NEXT: slice_stored_by_callee.k:40:14: note [I900N]: the slice borrows this temporary
// CHECK: slice_stored_by_callee.k:41:16: error [SC001E]: a slice that borrows a temporary is stored by 'keep_twice' past the call, but the temporary is destroyed at the end of the statement
// CHECK-NEXT: slice_stored_by_callee.k:41:16: note [I900N]: the slice borrows this temporary
// CHECK: slice_stored_by_callee.k:43:13: error [SC001E]: a slice that borrows a temporary is stored by 'put' past the call, but the temporary is destroyed at the end of the statement
// CHECK-NEXT: slice_stored_by_callee.k:43:13: note [I900N]: the slice borrows this temporary
// CHECK: slice_stored_by_callee.k:44:19: error [SC001E]: a slice that borrows a temporary is stored by 'put_inout' past the call, but the temporary is destroyed at the end of the statement
// CHECK-NEXT: slice_stored_by_callee.k:44:19: note [I900N]: the slice borrows this temporary
// CHECK: slice_stored_by_callee.k:45:10: error [SC001E]: a slice that borrows a temporary is stored by 'keep' past the call, but the temporary is destroyed at the end of the statement
// CHECK-NEXT: slice_stored_by_callee.k:45:10: note [I900N]: the slice borrows this temporary
// CHECK: slice_stored_by_callee.k:46:13: error [SC001E]: a 'Holder' that borrows a temporary initializes 'h', but the temporary is destroyed at the end of the statement
// CHECK-NEXT: slice_stored_by_callee.k:46:20: note [I900N]: the 'Holder' borrows this temporary
// CHECK: slice_stored_by_callee.k:47:11: error [SC001E]: a slice that borrows a temporary is stored by 'set' past the call, but the temporary is destroyed at the end of the statement
// CHECK-NEXT: slice_stored_by_callee.k:47:11: note [I900N]: the slice borrows this temporary
