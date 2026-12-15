ffi "c++" import "ffi_header_noexcept.h"
ffi "c" import "stdlib.h" as c

ffi "c" fn c_sure(x: i32) -> i32 { return boom(x) }
ffi "c" fn c_old(x: i32) -> i32 { return boom(x) }
ffi "c" fn c_maybe(x: i32) -> i32 { return boom(x) }
ffi "c" fn c_given(x: i32) -> i32
ffi "c" fn kairo_global_alloc(size: usize, align: usize) -> unsafe *u8
pub ffi "c++" fn cxx_sure(x: i32) -> i32 { return boom(x) }
pub ffi "c++" fn cxx_plain(x: i32) -> i32 { return boom(x) }

// Its private member makes it befriend the functions above.
pub class P {
    var a: i32
    pub fn P(self, a: i32) { self.a = a }
}

fn main() -> i32 {
    if c::getenv("C") != &null { return abort_c() }
    if c::getenv("CXX") != &null { return abort_cxx() }
    return check()
}

// --- lit wiring -----------------------------------------------------------
// An `ffi` function that a header also declares is the header's function
// declared again: it is `noexcept` exactly when the header says so, and an
// exception that reaches such a definition ends the program. The header of
// kairo_global_alloc is one only the builtin library imports.
//
// RUN: { %kairo %s --print-ir-no-deps -o /dev/null 2>/dev/null || true; } | %FileCheck %s --check-prefix=IR
// IR-DAG: c_sure(signed int x) noexcept;
// IR-DAG: c_old(signed int x) noexcept;
// IR-DAG: c_maybe(signed int x);
// IR-DAG: c_given(signed int x) noexcept;
// IR-DAG: kairo_global_alloc({{.*}}) noexcept;
// IR-DAG: cxx_sure(signed int x) noexcept;
// IR-DAG: cxx_plain(signed int x);
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s %S/ffi_header_noexcept_host.cc -o %t.exe --cache-dir %t.d
// RUN: %t.exe
// RUN: env C=1 not --crash %t.exe
// RUN: env CXX=1 not --crash %t.exe
