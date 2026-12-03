// Whether a C++ type has a default is clang's default-constructor lookup:
// a constructor template that needs an argument, an implicit default
// constructor that is deleted (a reference member, a member with no
// default) and a default constructor that is not public all leave the type
// without one. A field of it that a constructor leaves out and a local
// without an initializer are errors in Kairo's checks, not in the backend.

ffi "c++" import "<functional>";
ffi "c++" import "cxx_default_ctor_lookup.h";

class Holder {
    pub var w: cxx::std::reference_wrapper<i32>
    pub var t: TmplOnly
    pub var r: RefPriv
    pub var m: NoDefPriv
    pub var p: PrivDef
    fn Holder(self) { }
}

fn locals() {
    var w: cxx::std::reference_wrapper<i32>
    var t: TmplOnly
    var r: RefPriv
    var m: NoDefPriv
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK-DAG: cxx_default_ctor_lookup.k:17:8: error [SC173E]: constructor of 'Holder' does not initialize field 'w', and '{{.*}}' has no default constructor
// CHECK-DAG: cxx_default_ctor_lookup.k:17:8: error [SC173E]: constructor of 'Holder' does not initialize field 't', and 'TmplOnly' has no default constructor
// CHECK-DAG: cxx_default_ctor_lookup.k:17:8: error [SC173E]: constructor of 'Holder' does not initialize field 'r', and 'RefPriv' has no default constructor
// CHECK-DAG: cxx_default_ctor_lookup.k:17:8: error [SC173E]: constructor of 'Holder' does not initialize field 'm', and 'NoDefPriv' has no default constructor
// CHECK-DAG: cxx_default_ctor_lookup.k:17:8: error [SC173E]: constructor of 'Holder' does not initialize field 'p', and 'PrivDef' has no default constructor
// CHECK-DAG: cxx_default_ctor_lookup.k:21:5: error [SC179E]: 'w' is declared without an initializer, and '{{.*}}' has no default constructor
// CHECK-DAG: cxx_default_ctor_lookup.k:22:5: error [SC179E]: 't' is declared without an initializer, and 'TmplOnly' has no default constructor
// CHECK-DAG: cxx_default_ctor_lookup.k:23:5: error [SC179E]: 'r' is declared without an initializer, and 'RefPriv' has no default constructor
// CHECK-DAG: cxx_default_ctor_lookup.k:24:5: error [SC179E]: 'm' is declared without an initializer, and 'NoDefPriv' has no default constructor
// CHECK-NOT: CL001E
