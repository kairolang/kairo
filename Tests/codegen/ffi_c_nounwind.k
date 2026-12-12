// A function an imported header declares with C linkage and no exception
// specification is nounwind: a call from a Kairo function to it is a plain
// call, with no landing pad, on every target, whether or not the header marks
// it nothrow (glibc's do; musl's, the BSDs', Darwin's and the Windows SDKs'
// don't). `isatty` comes from the C library's unistd.h, `c_add` from a C
// header and `c_sub` from an extern "C" declaration in a C++ header.
// Unchanged: `c_throws`, declared `noexcept(false)`; `cxx_mul`, with C++
// linkage; and `cb`, a Kairo `@unwind ffi "c" fn`, whose Kairo callers still
// let it unwind.

ffi "c" import "unistd.h" as c
ffi "c" import "ffi_c_nounwind.h"
ffi "c++" import "ffi_c_nounwind_cxx.hh"

// calls a function that may throw, so it is not inferred pure (and nounwind)
@unwind
ffi "c" fn cb(x: i32) -> i32 {
    return cxx_mul(x, 2)
}

pub fn tty() -> i32 {
    return c::isatty(1)
}

pub fn add() -> i32 {
    return c_add(1, 2)
}

pub fn sub() -> i32 {
    return c_sub(3, 1)
}

pub fn throws() -> i32 {
    return c_throws(4)
}

pub fn mul() -> i32 {
    return cxx_mul(2, 3)
}

pub fn own() -> i32 {
    return cb(5)
}

// --- lit wiring ---
// REQUIRES: sysroot-x86_64-linux-musl, sysroot-x86_64-windows-gnu
// RUN: rm -rf %t.d
// RUN: %kairo %s --emit=llvm-ir -O0 --target=x86_64-linux-musl --cache-dir %t.d/musl
// RUN: %FileCheck %s --check-prefix=IR < %t.d/musl/ffi_c_nounwind.ll
// RUN: %kairo %s --emit=llvm-ir -O0 --target=x86_64-windows-gnu --cache-dir %t.d/win
// RUN: %FileCheck %s --check-prefix=IR < %t.d/win/ffi_c_nounwind.ll
// IR-LABEL: define {{.*}}@_ZN14ffi_c_nounwind3ttyEv()
// IR-NOT: invoke
// IR: = call i32 @isatty(
// IR-LABEL: define {{.*}}@_ZN14ffi_c_nounwind3addEv()
// IR-NOT: invoke
// IR: = call i32 @c_add(
// IR-LABEL: define {{.*}}@_ZN14ffi_c_nounwind3subEv()
// IR-NOT: invoke
// IR: = call i32 @c_sub(
// IR-LABEL: define {{.*}}@_ZN14ffi_c_nounwind6throwsEv()
// IR: = invoke {{.*}}i32 @c_throws(
// IR-LABEL: define {{.*}}@_ZN14ffi_c_nounwind3mulEv()
// IR: = invoke noundef i32 @_Z7cxx_mulii(
// IR-LABEL: define {{.*}}@_ZN14ffi_c_nounwind3ownEv()
// IR: = invoke {{.*}}i32 @cb(
