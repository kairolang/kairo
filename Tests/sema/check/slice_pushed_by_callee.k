// A slice parameter a method pushes or inserts into a vector, a map or a
// set it can reach past the call is stored there (collections.mdx, How
// long a slice literal's storage lives): a slice literal or a temporary
// vector passed for it dangles once the statement ends, in a field's
// container or a static one. An error at the argument with a note at the
// temporary. A view of a local kept in a local's container, and an element
// that is no view, are fine.

class Keeper {
    pub var held:  [[i32;]]
    pub var by_id: {i32: [i32;]}
    pub var ints:  [i32]

    fn add(self, s: [i32;]) {
        self.held.push(s)
    }

    fn put(self, id: i32, s: [i32;]) {
        self.by_id.insert(id, s)
    }

    fn add_int(self, n: i32) {
        self.ints.push(n)
    }
}

var registry: [[i32;]] = []

fn enroll(s: [i32;]) {
    registry.push(s)
}

fn make_vec() -> [i32] {
    var v: [i32] = [1, 2]
    return v
}

fn main() -> i32 {
    var k = Keeper()
    k.add(make_vec())
    k.add([3, 4])
    k.put(1, make_vec())
    var v = make_vec()
    k.add(v)
    k.add_int(5)
    enroll(make_vec())
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: slice_pushed_by_callee.k:40:11: error [SC001E]: a slice that borrows a temporary is stored by 'add' past the call, but the temporary is destroyed at the end of the statement
// CHECK-NEXT: slice_pushed_by_callee.k:40:11: note [I900N]: the slice borrows this temporary
// CHECK: slice_pushed_by_callee.k:41:11: error [SC001E]: a slice that borrows a temporary is stored by 'add' past the call, but the temporary is destroyed at the end of the statement
// CHECK-NEXT: slice_pushed_by_callee.k:41:11: note [I900N]: the slice borrows this temporary
// CHECK: slice_pushed_by_callee.k:42:14: error [SC001E]: a slice that borrows a temporary is stored by 'put' past the call, but the temporary is destroyed at the end of the statement
// CHECK-NEXT: slice_pushed_by_callee.k:42:14: note [I900N]: the slice borrows this temporary
// CHECK: slice_pushed_by_callee.k:46:12: error [SC001E]: a slice that borrows a temporary is stored by 'enroll' past the call, but the temporary is destroyed at the end of the statement
// CHECK-NEXT: slice_pushed_by_callee.k:46:12: note [I900N]: the slice borrows this temporary
