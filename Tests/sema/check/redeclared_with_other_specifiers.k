// A function's declarations are one function, so each says the same of it:
// `const`, `volatile`, who may name it, and its linkage. A definition that
// writes no visibility, or no linkage, takes its declaration's

fn pure(x: i32) const -> i32
fn pure(x: i32) -> i32 { return x }
// CHECK: redeclared_with_other_specifiers.k:[[@LINE-1]]:1: error [R039E]: 'pure' redeclared {{.*}}const

fn wild(x: i32) volatile -> i32
fn wild(x: i32) -> i32 { return x }
// CHECK: redeclared_with_other_specifiers.k:[[@LINE-1]]:1: error [R039E]: 'wild' redeclared {{.*}}volatile

pub fn seen(x: i32) -> i32
priv fn seen(x: i32) -> i32 { return x }
// CHECK: redeclared_with_other_specifiers.k:[[@LINE-1]]:{{[0-9]+}}: error [R039E]: 'seen' redeclared as 'priv'; the parameter types are identical, so this is one function
// CHECK: redeclared_with_other_specifiers.k:[[@LINE-3]]:{{[0-9]+}}: note [R039N]: previously declared here as 'pub'

ffi "c" fn linked(x: i32) -> i32
ffi "c++" fn linked(x: i32) -> i32 { return x }
// CHECK: redeclared_with_other_specifiers.k:[[@LINE-1]]:{{[0-9]+}}: error [R038E]: 'linked' redeclared with a different ABI

fn same(x: i32) const -> i32
fn same(x: i32) const -> i32 { return x }
pub fn open(x: i32) -> i32
pub fn open(x: i32) -> i32 { return x }
pub fn bare(x: i32) -> i32
fn bare(x: i32) -> i32 { return x }
fn hidden(x: i32) -> i32
priv fn hidden(x: i32) -> i32 { return x }
ffi "c" fn c_named(x: i32) -> i32
fn c_named(x: i32) -> i32 { return x }

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
