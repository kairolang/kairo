ffi "c++" import "vector"

pub class Mv {
    pub var v: i32
    pub fn Mv(self) = default

    @move
    pub fn Mv(self, other: Self) {
        self.v  = other.v
        other.v = 0
    }
}

fn add_mv(const m: Mv) {
    var v: cxx::std::vector<Mv>
    v.push_back(m)
}

fn main() -> i32 {
    var m = Mv()
    add_mv(m)
    return 0
}

// --- lit wiring ---
// A borrowed value of a Kairo record with no copy and no `copy` method,
// handed to push_back's `const T&`: SC182E at the argument, with no fix-it,
// a note at the C++ function and one at the record. Type checking reads the
// C++ body and reports the same.
// RUN: rm -rf %t.d
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="fix-it:"
// RUN: { %kairo %s -o %t.exe --cache-dir %t.d 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="in instantiation of" --implicit-check-not="fix-it:"
//
// CHECK: borrowed_copy_no_copy_method.k:16:17: error [SC182E]: cannot copy a value of type 'Mv': it declares a move constructor and no copy constructor
// CHECK: note [I900N]: the C++ function is declared here: it takes the argument by reference, and its body copies it
// CHECK: borrowed_copy_no_copy_method.k:3:{{[0-9]+}}: note [I900N]: type declared here
