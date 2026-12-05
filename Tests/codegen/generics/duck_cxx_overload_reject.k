// A `: type` parameter's value passed to an imported overload set that is
// not a template is checked at each instance: no error where the body is
// written, and an instance whose type no overload takes fails there, in
// the body, with the instantiation named.

ffi "c++" import "inputs/duck_cxx_overload.h";

class Point {
    pub var x: i32 = 0
}

fn <T: type> tag(x: T) -> i32 {
    return pick(x)
}

fn main() -> i32 {
    return tag(Point())
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s -fduck-generics --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: SC063E
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: { %kairo %s -fduck-generics -o %t.exe --cache-dir %t.d 2>&1 || true; } | %FileCheck %s --check-prefix=CXX
// CXX: duck_cxx_overload_reject.k:13:{{[0-9]+}}: error [CL001E]: no matching function for call to 'pick'
// CXX: note [I900N]: in instantiation of function template specialization
