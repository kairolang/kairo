// A function an allocation attribute replaces, called through its module's
// path: the one error names the attribute, not the function's visibility.

import builtin::base::alloc

class Box {
    pub var v: i32
    fn Box(self, v: i32) { self.v = v }
}

fn main() -> i32 {
    var *a = alloc::create<Box>(1)
    var b? = alloc::create_slice<Box>(2)
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: create_by_name_path.k:12:{{[0-9]+}}: error [SC381E]: 'create' is not called by name; write '@create T(args)'
// CHECK: create_by_name_path.k:13:{{[0-9]+}}: error [SC381E]: 'create_slice' is not called by name; write '@alloc(count: n) T'
