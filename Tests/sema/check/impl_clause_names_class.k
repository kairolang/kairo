// The `impl` clause of a type names interfaces: a class there is SC166E, on a
// class, a struct, a union, a generic class and an `extend` block.

class V2 { }
interface I { fn a(const self) -> i32 }
class C impl V2 { }
struct S impl V2 { var x: i32 }
union U impl V2 { var x: i32 }
class <T> G impl V2 { }
class X { pub fn a(const self) -> i32 { return 1 } }
extend X impl V2 { }
extend X impl I, V2 { }
extend i32 impl V2 { }

fn main() -> i32 { return 0 }

// --- lit wiring ---
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not='error ['
// CHECK: impl_clause_names_class.k:6:14: error [SC166E]: 'V2' is not an interface; an 'impl' clause names interfaces
// CHECK: :7:15: error [SC166E]: 'V2' is not an interface
// CHECK: :8:14: error [SC166E]: 'V2' is not an interface
// CHECK: :9:18: error [SC166E]: 'V2' is not an interface
// CHECK: :11:15: error [SC166E]: 'V2' is not an interface
// CHECK: :12:18: error [SC166E]: 'V2' is not an interface
// CHECK: :13:17: error [SC166E]: 'V2' is not an interface
