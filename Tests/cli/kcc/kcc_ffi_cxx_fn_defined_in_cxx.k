// A `pub ffi "c++" fn` with no body, declared in a module other than the
// program's main one, is the C++ function of that module's namespace
// (inputs/ffi_cxx_fn: calc.k is `namespace calc`, impl.cpp defines it). Called
// from Kairo (main.k, built with kairo) and from C++ (main.cpp, which
// includes calc.k, built with kcc); both reach the one definition.
fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d && cd %t.d
// RUN: %kcc %S/inputs/ffi_cxx_fn/main.cpp %S/inputs/ffi_cxx_fn/impl.cpp -o %t.d/app
// RUN: %t.d/app | %FileCheck %s --check-prefix=CXX --match-full-lines
// CXX: 42
// RUN: %kairo %S/inputs/ffi_cxx_fn/main.k %S/inputs/ffi_cxx_fn/calc.k %S/inputs/ffi_cxx_fn/impl.cpp -o %t.d/app2
// RUN: %t.d/app2 | %FileCheck %s --check-prefix=KAIRO --match-full-lines
// KAIRO: 42
