interface Named { fn name(const self) -> i32 }
interface Other { fn other(const self) -> i32 }
struct A { var x: i32 }
struct B { var x: i32 }
struct AO { var x: i32 }
extend A impl Named { fn name(const self) -> i32 = 7 }
extend AO impl Named { fn name(const self) -> i32 = 3 }
extend AO impl Other { fn other(const self) -> i32 = 4 }
class Base { pub var b: i32 }
class Unrelated { pub var e: i32 }

fn <T impl Named> nm(const x: T) -> i32 = x.name()
fn <T derives Base> from_base(const x: T) -> i32 = 1
fn <T: class> only_class(x: T) -> i32 = 1
fn <T> by_size(x: T) -> i32 requires sizeof T == 1 { return 1 }
fn <T impl Named> either(const x: T) -> i32 = 10 + x.name()
fn <T impl Other> either(const x: T) -> i32 = 20 + x.other()
class <T impl Named> Holder { pub var v: T  pub fn Holder(self, v: T) { self.v = v } }

fn main() -> i32 {
    var b = B { x: 1 }
    nm(b)                         // the inferred B has no 'name'
    nm(5)                         // the inferred i32 has none either
    var u = Unrelated { e: 1 }
    from_base(u)                  // does not derive Base
    only_class(b)                 // a struct is not a class
    by_size(5)                    // requires false for i32
    either(AO { x: 0 })           // both bounds hold
    var h = Holder(5)             // the class infers T = i32, which has no 'name'
    return 0
}

// --- lit wiring ---
// A type deduced at a call that fails the bound of its parameter is an error at the call,
// and names the interface (or base, or kind) and the deduced type. A requires clause that
// is false for the deduced type, two generics whose bounds both hold, and a class built
// with an argument that breaks its bound are the same.
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: infer_bound_errors.k:{{[0-9]+}}:{{[0-9]+}}: error [SC162E]: 'B' does not conform to 'Named': no member 'name' with the requirement's signature
// CHECK: infer_bound_errors.k:{{[0-9]+}}:{{[0-9]+}}: error [SC162E]: 'i32' does not conform to 'Named': no member 'name' with the requirement's signature
// CHECK: infer_bound_errors.k:{{[0-9]+}}:{{[0-9]+}}: error [SC156E]: 'Unrelated' does not derive 'Base'
// CHECK: infer_bound_errors.k:{{[0-9]+}}:{{[0-9]+}}: error [SC292E]: 'B' is not a class, so it cannot be 'T'
// CHECK: infer_bound_errors.k:{{[0-9]+}}:{{[0-9]+}}: error [SC300E]: 'by_size<i32>' cannot be used: its 'requires' clause does not hold
// CHECK: infer_bound_errors.k:{{[0-9]+}}:{{[0-9]+}}: error [SC064E]: call to 'either' is ambiguous
// CHECK: infer_bound_errors.k:{{[0-9]+}}:{{[0-9]+}}: error [SC162E]: 'i32' does not conform to 'Named'
