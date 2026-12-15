// A function an allocation attribute replaces is protected in the builtin
// library: named anywhere but as a call's callee, it is out of reach.

import builtin::base::alloc::*

class Box {
    pub var v: i32
    fn Box(self, v: i32) { self.v = v }
}

fn main() -> i32 {
    var f = create_slice<Box>
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: create_by_name_value.k:12:13: error [R047E]: 'create_slice' is imported but is declared protected: visible only in the files of its module
