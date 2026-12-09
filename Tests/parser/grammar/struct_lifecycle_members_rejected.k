// A struct is its fields: copying, moving and destroying one does the same
// to each field, so its body may not declare a @copy or @move constructor or
// a destructor (`op finally`), written out, defaulted or deleted. A union
// follows the struct rules, and so does a member inside a visibility group.
// Each bad member costs one diagnostic and the members around it keep
// parsing; constructors and operators stay allowed.

struct Dtor {
    var x: i32
    fn op finally(self) { }
}

struct Copies {
    var x: i32
    fn Copies(self, v: i32) { self.x = v }
    @copy fn Copies(self, const other: Self) { self.x = other.x }
    fn op ==(self, o: Self) -> bool { return self.x == o.x }
}

struct Moves {
    var x: i32
    @move fn Moves(self, other: Self) = default
}

struct DeletedCopy {
    var x: i32
    @copy fn DeletedCopy(self, const other: Self) = delete
}

union U {
    var a: i32
    var b: f32
    fn op finally(self) = delete
}

struct Grouped {
    pub {
        var x: i32
        fn op finally(self) { }
    }
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --syntax-only 2>&1 1>/dev/null || true; } | %FileCheck %s
// CHECK: struct_lifecycle_members_rejected.k:10:5: error [S110E]: a struct cannot declare a destructor ('op finally'); a struct runs no code of its own when it is copied, moved or destroyed
// CHECK-NEXT: note [S110N]: declare the type as a 'class' to give it its own copy, move or destruction
// CHECK: struct_lifecycle_members_rejected.k:16:11: error [S110E]: a struct cannot declare a '@copy' constructor
// CHECK: struct_lifecycle_members_rejected.k:22:11: error [S110E]: a struct cannot declare a '@move' constructor
// CHECK: struct_lifecycle_members_rejected.k:27:11: error [S110E]: a struct cannot declare a '@copy' constructor
// CHECK: struct_lifecycle_members_rejected.k:33:5: error [S110E]: a union cannot declare a destructor ('op finally'); a union runs no code of its own
// CHECK: struct_lifecycle_members_rejected.k:39:9: error [S110E]: a struct cannot declare a destructor ('op finally')
// CHECK-NOT: error [
