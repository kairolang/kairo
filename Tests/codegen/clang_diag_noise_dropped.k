ffi "c++" import "priv_copy.h";

pub class Holder {
    pub var guard: PrivCopy

    pub fn Holder(self) { }
}

pub fn twin(const h: Holder) {
    var c = h
}

// A clang error in generated code is reported at its Kairo location with
// clang's own notes, but two kinds of clang text carry no information for
// a Kairo user and are dropped: a "'X' declared here" note about a Kairo
// module namespace that lands in a .k file, and the filler fix-it message
// "apply the change suggested by the backend". The member note and the
// note into the C++ library header stay. The copy of `Holder`, whose
// `guard` has a private copy constructor, is Kairo's own error and never
// reaches the backend.

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s -c -o %t.o --error-format=pretty --no-color 2>&1 || true; } | %FileCheck %s --implicit-check-not='apply the change suggested' --implicit-check-not="clang_diag_noise_dropped' declared here"
// CHECK: [SC182E] cannot copy a value of type 'Holder': its field 'guard' is not copyable
// CHECK-NOT: CL001E
