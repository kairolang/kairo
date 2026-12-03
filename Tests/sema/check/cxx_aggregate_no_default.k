// A C++ aggregate whose implicit default constructor clang deletes (a
// const member, a reference member, a member with no default) has no
// default in Kairo either: a field of it that a constructor leaves out and
// a local without an initializer are Kairo's errors, not the backend's.

ffi "c++" import "cxx_aggregate_default.h"

class Holder {
    pub var c: ConstAgg
    pub var r: RefAgg
    pub var n: NoDefAgg
    pub var t: Agg<const i32>
    fn Holder(self) { }
}

fn locals() {
    var c: ConstAgg
    var r: RefAgg
    var n: NoDefAgg
    var t: Agg<const i32>
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK-DAG: cxx_aggregate_no_default.k:13:8: error [SC173E]: constructor of 'Holder' does not initialize field 'c', and 'ConstAgg' has no default constructor
// CHECK-DAG: cxx_aggregate_no_default.k:13:8: error [SC173E]: constructor of 'Holder' does not initialize field 'r', and 'RefAgg' has no default constructor
// CHECK-DAG: cxx_aggregate_no_default.k:13:8: error [SC173E]: constructor of 'Holder' does not initialize field 'n', and 'NoDefAgg' has no default constructor
// CHECK-DAG: cxx_aggregate_no_default.k:13:8: error [SC173E]: constructor of 'Holder' does not initialize field 't', and '{{.*}}' has no default constructor
// CHECK-DAG: cxx_aggregate_no_default.k:17:5: error [SC179E]: 'c' is declared without an initializer, and 'ConstAgg' has no default constructor
// CHECK-DAG: cxx_aggregate_no_default.k:18:5: error [SC179E]: 'r' is declared without an initializer, and 'RefAgg' has no default constructor
// CHECK-DAG: cxx_aggregate_no_default.k:19:5: error [SC179E]: 'n' is declared without an initializer, and 'NoDefAgg' has no default constructor
// CHECK-DAG: cxx_aggregate_no_default.k:20:5: error [SC179E]: 't' is declared without an initializer, and '{{.*}}' has no default constructor
// CHECK-NOT: CL001E

// RUN: { %kairo %s -c -o %t.o 2>&1 || true; } | %FileCheck %s --check-prefix=BACKEND
// BACKEND-NOT: CL001E
// BACKEND: error [SC1{{7[39]}}E]
// BACKEND-NOT: CL001E
