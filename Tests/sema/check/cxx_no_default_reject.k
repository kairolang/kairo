// A C++ type with no usable default constructor has no default value: a
// local or a field without an initializer that nothing builds is the
// no-default error in Kairo's checks, not a backend failure.

ffi "c++" import "../../codegen/ctor_cxx_field_no_default.h";

class Skips {
    pub var d: DelDef
    fn Skips(self) { }
}

fn main() -> i32 {
    var x: NoDef
    var y: DelDef
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK:      cxx_no_default_reject.k:9:8: error [SC173E]: constructor of 'Skips' does not initialize field 'd', and 'DelDef' has no default constructor
// CHECK-NEXT: cxx_no_default_reject.k:8:9: note [I900N]: 'd' is declared here without an initializer
// CHECK:      cxx_no_default_reject.k:13:5: error [SC179E]: 'x' is declared without an initializer, and 'NoDef' has no default constructor
// CHECK:      cxx_no_default_reject.k:14:5: error [SC179E]: 'y' is declared without an initializer, and 'DelDef' has no default constructor
// CHECK-NOT:  CL001E
