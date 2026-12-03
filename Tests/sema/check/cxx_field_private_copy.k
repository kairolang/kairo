// A C++ copy constructor that is not public cannot be called from Kairo: a
// copy of such a type, or of a class holding one by value, is SC182E, not
// an error of the backend. A derived class's copy may call a protected
// one.

ffi "c++" import "cxx_field_private_copy.h"

class Holder {
    pub var guard: PrivCopy
    fn Holder(self) { }
}

class Derived derives ProtCopy {
    pub var k: i32 = 0
    fn Derived(self) { }
}

fn twin(const h: Holder) -> i32 {
    var c = h
    return c.guard.v
}

fn direct(const p: PrivCopy) -> i32 {
    var c = p
    return c.v
}

fn derived(const d: Derived) -> i32 {
    var c = d
    return c.k
}

fn main() { }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK-DAG: cxx_field_private_copy.k:19:13: error [SC182E]: cannot copy a value of type 'Holder': its field 'guard' is not copyable
// CHECK-DAG: cxx_field_private_copy.k:24:13: error [SC182E]: cannot copy a value of type 'PrivCopy'
// The derived class copies through its base's protected copy.
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=NOT
// NOT-NOT: cxx_field_private_copy.k:29:
