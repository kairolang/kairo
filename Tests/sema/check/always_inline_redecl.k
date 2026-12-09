// `@always_inline` holds across a redeclaration chain as `inline` does:
// every declaration carries it or none does (R039E, the other declaration
// in the note), a forward declaration and its definition, or an in-class
// declaration and its out-of-line definition, alike. With `@no_inline` on
// another declaration of the function it is SC400E, as on one declaration,
// with a note at the `@no_inline` one and a fix-it that removes
// `@always_inline`.

@always_inline
priv fn fwd(n: i32) -> i32

priv fn fwd(n: i32) -> i32 { return n }

priv fn late(n: i32) -> i32

@always_inline
priv fn late(n: i32) -> i32 { return n }

@always_inline
priv fn split(n: i32) -> i32

@no_inline
priv fn split(n: i32) -> i32 { return n }

@always_inline
priv fn agree(n: i32) -> i32

@always_inline
priv fn agree(n: i32) -> i32 { return n }

priv class Box {
    @always_inline
    fn get(self) -> i32

    @no_inline
    fn put(self) -> i32

    @always_inline
    fn both(self) -> i32
}

fn Box::get(self) -> i32 { return 1 }

@always_inline
fn Box::put(self) -> i32 { return 2 }

@always_inline
fn Box::both(self) -> i32 { return 3 }

fn main() -> i32 {
    var b = Box()
    return fwd(0) + late(0) + split(0) + agree(0) + b.get() + b.put() + b.both()
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: always_inline_redecl.k:12:{{[0-9]+}}: error [R039E]: 'fwd' redeclared with no '@always_inline'
// CHECK-DAG: always_inline_redecl.k:10:{{[0-9]+}}: note [R039N]: previously declared here with '@always_inline'
// CHECK-DAG: always_inline_redecl.k:17:{{[0-9]+}}: error [R039E]: 'late' redeclared with '@always_inline'
// CHECK-DAG: always_inline_redecl.k:14:{{[0-9]+}}: note [R039N]: previously declared here with no '@always_inline'
// CHECK-DAG: always_inline_redecl.k:19:1: error [SC400E]: 'split': '@always_inline' and '@no_inline' contradict each other
// CHECK-DAG: always_inline_redecl.k:23:{{[0-9]+}}: note{{.*}}: another declaration of 'split' is marked '@no_inline'
// CHECK-DAG: always_inline_redecl.k:42:{{[0-9]+}}: error [R039E]: 'get' redeclared with no '@always_inline'
// CHECK-DAG: always_inline_redecl.k:33:{{[0-9]+}}: note [R039N]: previously declared here with '@always_inline'
// CHECK-DAG: always_inline_redecl.k:44:1: error [SC400E]: 'put': '@always_inline' and '@no_inline' contradict each other
// CHECK-DAG: always_inline_redecl.k:36:{{[0-9]+}}: note{{.*}}: another declaration of 'put' is marked '@no_inline'

// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=FIX
// FIX: always_inline_redecl.k:19:1: error [SC400E]
// FIX: fix-it:"{{.*}}always_inline_redecl.k":{19:1-19:15}:""
