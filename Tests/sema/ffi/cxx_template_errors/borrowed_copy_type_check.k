ffi "c++" import "vector"
ffi "c++" import "memory"
ffi "c++" import "inputs/copy_shapes.h"

pub class Mv {
    pub var v: i32
    pub fn Mv(self) = default

    @move
    pub fn Mv(self, other: Self) {
        self.v  = other.v
        other.v = 0
    }
}

fn library(const m: Mv, const s: string, p: *const string) {
    var v: cxx::std::vector<Mv>
    var w: cxx::std::vector<string>
    v.push_back(m)
    w.push_back(s)
    w.push_back(*p)
    w.emplace_back(s)
    v.assign(3, m)
    v.resize(3, m)
}

fn header(const m: Mv) {
    give_back(m)
    in_auto(m)
    in_cast(m)
    in_new(m)
    shapes::first(m)
}

fn methods(const m: Mv) {
    var h: Holder<Mv>
    h.keep(m)
    h.push(m)
}

fn main() -> i32 {
    return 0
}

// --- lit wiring ---
// A borrowed value that cannot be copied, given to a C++ `const T&` whose
// body copies it: type checking reports each call, library and header, with
// the copy written in the body, one or more calls down, or made by a
// container the body holds. A build prints the same errors once.
// RUN: rm -rf %t.d
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// RUN: { %kairo %s -o %t.exe --cache-dir %t.d 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
//
// CHECK: borrowed_copy_type_check.k:19:17: error [SC182E]: cannot copy a value of type 'Mv': it declares a move constructor and no copy constructor
// CHECK: vector.h:{{[0-9]+}}:{{[0-9]+}}: note [I900N]: the C++ function is declared here: it takes the argument by reference, and its body copies it
// CHECK: borrowed_copy_type_check.k:20:17: error [SC182E]: cannot copy a value of type 'string'
// CHECK: note [I900N]: 'string' has a 'copy' method: write 's.copy()' for an explicit copy
// CHECK: borrowed_copy_type_check.k:21:17: error [SC182E]: cannot copy a value of type 'string'
// CHECK: borrowed_copy_type_check.k:22:20: error [SC182E]: cannot copy a value of type 'string'
// CHECK: borrowed_copy_type_check.k:23:17: error [SC182E]: cannot copy a value of type 'Mv'
// CHECK: borrowed_copy_type_check.k:24:17: error [SC182E]: cannot copy a value of type 'Mv'
// CHECK: borrowed_copy_type_check.k:28:15: error [SC182E]: cannot copy a value of type 'Mv'
// CHECK: copy_shapes.h:6:{{[0-9]+}}: note [I900N]: the C++ function is declared here
// CHECK: borrowed_copy_type_check.k:29:13: error [SC182E]: cannot copy a value of type 'Mv'
// CHECK: borrowed_copy_type_check.k:30:13: error [SC182E]: cannot copy a value of type 'Mv'
// CHECK: borrowed_copy_type_check.k:31:12: error [SC182E]: cannot copy a value of type 'Mv'
// CHECK: borrowed_copy_type_check.k:32:19: error [SC182E]: cannot copy a value of type 'Mv'
// CHECK: borrowed_copy_type_check.k:37:12: error [SC182E]: cannot copy a value of type 'Mv'
// CHECK: borrowed_copy_type_check.k:38:12: error [SC182E]: cannot copy a value of type 'Mv'
