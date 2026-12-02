ffi "c++" import "inputs/tmember.h"

fn Q::f(self) -> i32 { return 1 }
fn Q::Q(self) { }
fn Q::op finally(self) { }

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// A member of a C++ class template exists per instance, so Kairo cannot
// define it out of line yet: SC116E at the definition, a note at the
// class template. No signature can match the pattern's, and the R031E
// this got ("does not match any declaration in 'Q'") pointed at a typo
// that is not there. Constructor and destructor alike.
//
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
//
// CHECK: define_template_member.k:3:1: error [SC116E]: defining 'Q::f' in Kairo is not yet supported: it is a member of a C++ class template
// CHECK-NEXT: tmember.h:1:{{[0-9]+}}: note [SC116N]: declared here
// CHECK: define_template_member.k:4:1: error [SC116E]: defining 'Q::Q' in Kairo is not yet supported: it is a member of a C++ class template
// CHECK: define_template_member.k:5:1: error [SC116E]: defining 'Q::op finally' in Kairo is not yet supported: it is a member of a C++ class template
