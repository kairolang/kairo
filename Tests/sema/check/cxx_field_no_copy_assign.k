// A class that declares no transfer and holds a C++ value that cannot be
// copied (a mutex) cannot be copied either, and one whose field cannot be
// assigned has no `op =`. Both are Kairo errors at the use, not the
// backend's. A C++ type with no usable assignment operator (a const
// member, a mutex) is not assignable, in a constructor too once the field
// exists: only the first write of a field the constructor must build
// builds it.

ffi "c++" import "<mutex>"
ffi "c++" import "cxx_field_no_copy_assign.h"

class Guarded {
    pub var guard: cxx::std::mutex
    pub var n:     i32             = 0
    fn Guarded(self) { }
}

class Pinned {
    pub var a: ConstAgg
    fn Pinned(self, x: i32) {
        self.a = ConstAgg { c: x }
        self.a = ConstAgg { c: x + 1 }
    }
}

class Locked {
    pub var guard: cxx::std::mutex
    fn Locked(self) {
        self.guard = cxx::std::mutex()
    }
}

fn take(g: Guarded) -> i32 {
    return g.n
}

fn copies(const g: Guarded) -> i32 {
    var c = g
    var h = Guarded()
    return c.n + take(h)
}

fn assigns() {
    var g = Guarded()
    var h = Guarded()
    g = h
    var a = ConstAgg { c: 1 }
    a = ConstAgg { c: 2 }
    var m:  cxx::std::mutex
    var m2: cxx::std::mutex
    m = m2
}

fn main() { }

// The field has no default, so the constructor's first write builds it,
// and building it from a const lvalue copies it: SC182E, not SC071E.
class Holder {
    pub var a: NoDefLock
    fn Holder(self, const src: NoDefLock) {
        self.a = src
    }
}

class NoCopy {
    pub var v: i32 = 0
    fn NoCopy(self, v: i32) {
        self.v = v
    }

    @copy fn NoCopy(self, const other: Self) = delete
}

class HoldsNoCopy {
    pub var n: NoCopy
    fn HoldsNoCopy(self, const src: NoCopy) {
        self.n = src
    }
}

// A `T?` holds its own value: assigning a mutex into one copies the mutex.
fn into_nullable() {
    var m: cxx::std::mutex
    var o: cxx::std::mutex? = null
    o = m
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK-DAG: cxx_field_no_copy_assign.k:22:9: error [SC071E]: cannot assign a 'ConstAgg': it has no usable assignment operator
// CHECK-DAG: cxx_field_no_copy_assign.k:29:9: error [SC071E]: cannot assign a 'mutex': it has no usable assignment operator
// CHECK-DAG: cxx_field_no_copy_assign.k:38:13: error [SC182E]: cannot copy a value of type 'Guarded': its field 'guard' is not copyable
// CHECK-DAG: cxx_field_no_copy_assign.k:40:23: error [SC182E]: cannot copy a value of type 'Guarded': its field 'guard' is not copyable
// CHECK-DAG: cxx_field_no_copy_assign.k:46:5: error [SC071E]: cannot assign a 'Guarded': its field 'guard' cannot be assigned
// CHECK-DAG: cxx_field_no_copy_assign.k:48:5: error [SC071E]: cannot assign a 'ConstAgg': it has no usable assignment operator
// CHECK-DAG: cxx_field_no_copy_assign.k:51:5: error [SC071E]: cannot assign a 'mutex': it has no usable assignment operator
// CHECK-DAG: cxx_field_no_copy_assign.k:61:18: error [SC182E]: cannot copy a value of type 'NoDefLock': its field 'm' is not copyable
// CHECK-DAG: cxx_field_no_copy_assign.k:77:18: error [SC182E]: cannot copy a value of type 'NoCopy': its copy constructor is deleted
// CHECK-DAG: cxx_field_no_copy_assign.k:85:9: error [SC182E]: cannot copy a value of type 'mutex'
// The first write builds the field; a split constructor's lvalue build is
// SC182E alone; no error reaches the backend's form.
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=NOT
// NOT-NOT: cxx_field_no_copy_assign.k:21:
// NOT-NOT: cxx_field_no_copy_assign.k:{{61|77|85}}:{{[0-9]+}}: error [SC071E]
// NOT-NOT: CL001E
