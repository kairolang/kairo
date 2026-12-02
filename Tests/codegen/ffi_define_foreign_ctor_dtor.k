ffi "c++" import "ffi_define_foreign_ctor_dtor.h"

fn Probe::Probe(self) { }
fn Probe::op finally(self) { }
fn Probe::f(self) -> i32 { return 7 }
fn Plain::Plain(self) = default

fn main() -> i32 {
    var p = Probe()
    var q = Plain()
    return p.f()
}

// --- lit wiring -----------------------------------------------------------
// A Kairo definition of a C++-declared constructor or destructor is not
// written out yet, a block body or `= default` alike. Each is SC116E at
// its definition with a note at the C++ declaration, and the compile
// stops there; dropped silently, the link failed on `Probe::Probe()` /
// `Probe::~Probe()` / `Plain::Plain()` naming no Kairo line. `Probe::f`
// beside them is an ordinary member definition: no error.
//
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: { %kairo %s -o %t.exe --cache-dir %t.d 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [L002E]" --implicit-check-not="error [SC"
// RUN: test ! -e %t.exe
//
// CHECK: ffi_define_foreign_ctor_dtor.k:3:1: error [SC116E]: defining '{{.*}}Probe' in Kairo is not yet supported: it is a C++ constructor
// CHECK-NEXT: ffi_define_foreign_ctor_dtor.h:2:{{[0-9]+}}: note [SC116N]: declared here
// CHECK: ffi_define_foreign_ctor_dtor.k:4:1: error [SC116E]: defining '{{.*}}~Probe' in Kairo is not yet supported: it is a C++ destructor
// CHECK-NEXT: ffi_define_foreign_ctor_dtor.h:3:{{[0-9]+}}: note [SC116N]: declared here
// CHECK: ffi_define_foreign_ctor_dtor.k:6:1: error [SC116E]: defining '{{.*}}Plain' in Kairo is not yet supported: it is a C++ constructor
// CHECK-NEXT: ffi_define_foreign_ctor_dtor.h:6:{{[0-9]+}}: note [SC116N]: declared here
