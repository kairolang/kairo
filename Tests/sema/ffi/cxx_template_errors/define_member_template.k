ffi "c++" import "inputs/nsmember.h"

fn <U> ns::R::mt(self, u: U) -> i32 { return 1 }
fn <U> G::mt(self, u: U) -> i32 { return 2 }

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// A member template of a C++ struct is a C++ function template: defining
// it in Kairo is SC116E at the definition, with a note at the C++
// declaration, whether the struct sits in a namespace or at global scope.
// `ns::R` has to resolve first: `R` lives in the header's table, so the
// qualifier is looked up by its spelling there; with this file's index for
// `R` it was R025E "no member named 'R'".
//
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: { %kairo %s -o %t.exe --cache-dir %t.d 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [R025E]" --implicit-check-not="error [L002E]"
// RUN: test ! -e %t.exe
//
// CHECK-DAG: define_member_template.k:3:1: error [SC116E]: defining '{{.*}}mt' in Kairo is not yet supported: it is a C++ function template
// CHECK-DAG: nsmember.h:5:{{[0-9]+}}: note [SC116N]: declared here
// CHECK-DAG: define_member_template.k:4:1: error [SC116E]: defining '{{.*}}mt' in Kairo is not yet supported: it is a C++ function template
// CHECK-DAG: nsmember.h:9:{{[0-9]+}}: note [SC116N]: declared here
