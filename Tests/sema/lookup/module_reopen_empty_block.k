// A module's first block may be empty: the blocks after it are still judged
// together, and a module nested in two of them has one visibility

pub module k { }
pub module k { pub module i { pub fn f() -> i32 { return 1 } } }
pub module k { priv module i { fn g() -> i32 { return 2 } } }

pub module twice { }
pub module twice { pub class C { } }
pub module twice { pub class C { } }

// accepted: a forward declaration and its definition, around an empty block
pub module ok { }
pub module ok { pub class D }
pub module ok { }
pub module ok { pub class D { pub fn D(self) { } } }

fn main() -> i32 {
    var d = ok::D()
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: module_reopen_empty_block.k:6:28: error [R001E]: module 'i' is reopened as 'priv', but its first block is 'pub'
// CHECK: module_reopen_empty_block.k:10:24: error [R029E]: redefinition of 'C'
