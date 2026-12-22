ffi "c++" import "define_foreign_gap.h"

fn Probe::Probe(self) { }
fn Probe::op finally(self) { }
fn Probe::g(self) -> i32 = default
fn Probe::h(self) -> i32 = delete
fn <T> ns::tf(x: T) -> i32 { return 2 }
static fn Q::s() -> i32 { return 1 }
fn Probe::f(self) -> i32 { return 7 }

fn main() -> i32 {
    var b: bool = "s"
    return 0
}

// --- lit wiring -----------------------------------------------------------
// Each definition of a C++ function that cannot be written in Kairo is
// SC116E at the definition with a note at the C++ declaration, once, without
// code generation. `Probe::f` is an ordinary member definition: no error.
// The rest of the file is still checked: the body error in `main`.
//
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
//
// CHECK: define_foreign_gap.k:3:1: error [SC116E]: defining '{{.*}}Probe' in Kairo is not yet supported: it is a C++ constructor
// CHECK-NEXT: define_foreign_gap.h:2:{{[0-9]+}}: note [SC116N]: declared here
// CHECK: define_foreign_gap.k:4:1: error [SC116E]: defining '{{.*}}~Probe' in Kairo is not yet supported: it is a C++ destructor
// CHECK-NEXT: define_foreign_gap.h:3:{{[0-9]+}}: note [SC116N]: declared here
// CHECK: define_foreign_gap.k:5:1: error [SC116E]: defining '{{.*}}g' in Kairo is not yet supported: it is a defaulted definition
// CHECK-NEXT: define_foreign_gap.h:5:{{[0-9]+}}: note [SC116N]: declared here
// CHECK: define_foreign_gap.k:6:1: error [SC116E]: defining '{{.*}}h' in Kairo is not yet supported: it is a deleted definition
// CHECK-NEXT: define_foreign_gap.h:6:{{[0-9]+}}: note [SC116N]: declared here
// CHECK: define_foreign_gap.k:7:1: error [SC116E]: defining '{{.*}}tf' in Kairo is not yet supported: it is a C++ function template
// CHECK-NEXT: define_foreign_gap.h:10:{{[0-9]+}}: note [SC116N]: declared here
// CHECK: define_foreign_gap.k:8:1: error [SC116E]: defining '{{.*}}s' in Kairo is not yet supported: it is a member of a C++ class template
// CHECK-NEXT: define_foreign_gap.h:14:{{[0-9]+}}: note [SC116N]: declared here
// CHECK: define_foreign_gap.k:12:19: error [SC028E]: cannot convert
