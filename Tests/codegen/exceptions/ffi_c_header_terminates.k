// A Kairo definition of a C function a header declares with no exception
// specification cannot say `noexcept` (C++ rejects the redeclaration) and
// inherits the header's nounwind, so a C++ exception through it was
// undefined: caught at -O0, lost at -O2. It ends in std::terminate at the
// definition's own frame, written as an out-of-line `fn lib::c_ns` too.
// `@no_unwind` on an `ffi "c"` function no header declares is its
// `noexcept`.
ffi "c++" import "ffi_c_header_terminates.hh"

ffi "c" fn c_bare(x: i32) -> i32 {
    return checked(x) + 1
}

fn lib::c_ns(x: i32) -> i32 {
    return checked(x) + 1
}

@no_unwind
ffi "c" fn c_own(x: i32) -> i32 {
    return checked(x) + 1
}

fn main() -> i32 {
    return 3 + guard(c_bare, -4)
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --print-ir-no-deps 2>&1 || true; } | %FileCheck %s --check-prefix=IR
// IR: extern "C" signed int c_bare(signed int x) {
// IR-NEXT: return [&]() noexcept -> signed int {
// IR: signed int (lib::c_ns)(signed int x) {
// IR-NEXT: return [&]() noexcept -> signed int {
// IR: extern "C" signed int c_own(signed int x) noexcept {

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe 2> %t.err; test $? -eq 134
// RUN: %FileCheck %s --check-prefix=ERR < %t.err
// ERR: terminat{{.*}}runtime_error
