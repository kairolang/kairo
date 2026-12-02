ffi "c++" import "inputs/tmember.h"

static fn Q::s() -> i32 { return 1 }
fn <T> tns::tf(x: T) -> i32 { return 2 }

fn main() -> i32 { return tns::tf(3) }

// --- lit wiring -----------------------------------------------------------
// A static member of a C++ class template and a C++ function template
// match their declarations, so they pass type checking, but neither is
// written out yet: SC116E at each definition with a note at the C++
// declaration. The static member went to the backend as `Q::s` and got
// clang's "requires template arguments" on a line Kairo had accepted.
//
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: { %kairo %s -o %t.exe --cache-dir %t.d 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [L002E]" --implicit-check-not="requires template arguments"
// RUN: test ! -e %t.exe
//
// CHECK-DAG: define_template_static.k:3:1: error [SC116E]: defining '{{.*}}s' in Kairo is not yet supported: it is a member of a C++ class template
// CHECK-DAG: define_template_static.k:4:1: error [SC116E]: defining '{{.*}}tf' in Kairo is not yet supported: it is a C++ function template
