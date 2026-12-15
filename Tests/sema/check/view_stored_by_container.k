// A slice pushed or inserted into a container of slices is stored there
// (collections.mdx, How long a slice literal's storage lives): a temporary
// vector or a slice literal passed for the element is a view of storage
// that dies with the statement. An error at the argument, for a local
// container as for a field's. A container of vectors takes the vector
// itself, and a view of a local is fine while both live.

fn make_vec() -> [i32] {
    return [1, 2, 3]
}

fn main() -> i32 {
    var v: [[i32;]] = []
    v.push(make_vec())
    v.push([4, 5])

    var m: {i32: [i32;]}
    m.insert(1, make_vec())

    var own: [[i32]] = []
    own.push(make_vec())
    own.push([6])

    var held = make_vec()
    v.push(held)
    return v.size() as i32
}

class <T> Bag {
    pub var s: T

    fn Bag(self, const s: T) {
        self.s = s
    }
}

extend <T> Bag<T> {
    fn put(self, const x: T) {
        self.s = x
    }
}

// A method of an `extend` block is told the slice from the receiver too.
fn extended() {
    var a = [1, 2]
    var b = Bag<[i32;]>(a)
    b.put(a)
    b.put(make_vec())
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: view_stored_by_container.k:14:12: error [SC484E]: a slice that borrows a temporary is stored by 'push' past the call, but the temporary is destroyed at the end of the statement
// CHECK-NEXT: view_stored_by_container.k:14:12: note [I900N]: the slice borrows this temporary
// CHECK: view_stored_by_container.k:15:12: error [SC484E]: a slice that borrows a temporary is stored by 'push' past the call, but the temporary is destroyed at the end of the statement
// CHECK-NEXT: view_stored_by_container.k:15:12: note [I900N]: the slice borrows this temporary
// CHECK: view_stored_by_container.k:18:17: error [SC484E]: a slice that borrows a temporary is stored by 'insert' past the call, but the temporary is destroyed at the end of the statement
// CHECK-NEXT: view_stored_by_container.k:18:17: note [I900N]: the slice borrows this temporary
// CHECK: view_stored_by_container.k:48:11: error [SC484E]: a slice that borrows a temporary is stored by 'put' past the call, but the temporary is destroyed at the end of the statement
// CHECK-NEXT: view_stored_by_container.k:48:11: note [I900N]: the slice borrows this temporary
