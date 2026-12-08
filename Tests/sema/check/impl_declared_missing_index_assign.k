// A declared `impl I` whose requirement is `op []=` is checked at the impl
// clause, with nothing using the type through `I`; a class that declares the
// operator conforms.

interface NeedsPlace {
    fn op []=(self, i: usize, v: i32)
}

class Empty impl NeedsPlace {
}

class Full impl NeedsPlace {
    pub fn op []=(self, i: usize, v: i32) { }
}

fn main() -> i32 {
    return 0
}

// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: impl_declared_missing_index_assign.k:9:18: error [SC162E]: 'Empty' declares 'impl NeedsPlace' but does not conform to it: it has no 'op []=' with the requirement's signature
// CHECK: impl_declared_missing_index_assign.k:6:5: note [I900N]: 'op []=' is required here
