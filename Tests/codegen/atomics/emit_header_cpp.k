// The header of a struct with an atomic field carries the field's class and its
// operations (inputs/header): C++ code reads and updates the field through them,
// and a plain read, an update, a write and a copy are errors there too. A
// compare-exchange of a float compares its bits, at compile time as at run time.
fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, default-sysroot, clang
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kcc -Xkairo --emit-headers=%t.d/h -I %S/inputs/header %S/inputs/header/counter.k %S/inputs/header/host.cc -I %t.d/h -o %t.d/app
// RUN: %t.d/app | %FileCheck %s --match-full-lines
// CHECK:      41 7
// CHECK-NEXT: 5 8
// CHECK-NEXT: 101 101
// CHECK-NEXT: 101 101
// RUN: %FileCheck %s --check-prefix=HDR < %t.d/h/counter.hh \
// RUN:   -DI64=%if host-darwin || host-windows %{"signed long long"%} %else %{"signed long"%}
// HDR: __kairo_atomic<[[I64]]> hits
// RUN: { %kcc -fsyntax-only -std=c++23 -I %t.d/h %S/inputs/header/refused.cc -DCASE=1 2>&1 || true; } | %FileCheck %s --check-prefix=READ
// READ: no viable conversion
// RUN: { %kcc -fsyntax-only -std=c++23 -I %t.d/h %S/inputs/header/refused.cc -DCASE=2 2>&1 || true; } | %FileCheck %s --check-prefix=UPDATE
// UPDATE: no viable overloaded '+='
// RUN: { %kcc -fsyntax-only -std=c++23 -I %t.d/h %S/inputs/header/refused.cc -DCASE=3 2>&1 || true; } | %FileCheck %s --check-prefix=WRITE
// WRITE: overload resolution selected deleted operator '='
// RUN: { %kcc -fsyntax-only -std=c++23 -I %t.d/h %S/inputs/header/refused.cc -DCASE=4 2>&1 || true; } | %FileCheck %s --check-prefix=COPY
// COPY: cannot be assigned because its copy assignment operator is implicitly deleted
