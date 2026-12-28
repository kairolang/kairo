// `ffi` stands on a free function only: a method of a class, of an `extend`
// block or of an interface cannot carry it.

class A {
    ffi "c" fn f(self) {}
}

struct B { var x: i32 }

extend B {
    ffi "c" fn g(self) {}
}

interface I {
    ffi "c" fn h(self)
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: ffi_on_member_rejected.k:5:{{[0-9]+}}: error [S048E]:
// CHECK: ffi_on_member_rejected.k:11:{{[0-9]+}}: error [S048E]:
// CHECK: ffi_on_member_rejected.k:15:{{[0-9]+}}: error [S048E]:
