// Where `long double` is binary64 an f64 argument, typed or a literal, is
// Exact against `double` and `long double` alike; to C++ only `double` is
// the identity, so the call takes the `double` overload, as clang's does,
// rather than being ambiguous (SC064E). `std::sqrt(x)` is the common case.
// On x86-64 hosts `long double` is f80, and the run checks the same pick.

ffi "c++" import "long_double_binary64_overload.h"
ffi "c++" import "cmath"

fn typed(x: f64) -> i32 {
    return pick(x)
}

fn literal() -> i32 {
    return pick(1.5)
}

fn root(x: f64) -> f64 {
    return cxx::std::sqrt(x)
}

fn main() -> i32 {
    var r = typed(2.0) + literal() * 10
    if root(16.0) == 4.0 {
        r += 100
    }

    return r
}

// --- lit wiring ---
// RUN: rm -rf %t.d && rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 111
// RUN: { %kairo %s --target=arm64-apple-macosx11.0 --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// RUN: { %kairo %s --target=aarch64-windows-gnu --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// RUN: { %kairo %s --target=x86_64-windows-msvc --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// RUN: rm -rf %t.o.d && %kairo %s --target=arm64-apple-macosx11.0 -c -o %t.o --cache-dir %t.o.d 2>&1 | %FileCheck %s --check-prefix=DIAG --allow-empty
// REQUIRES: sysroot-arm64-macosx, sysroot-aarch64-windows-gnu, sysroot-x86_64-windows-msvc
// DIAG-NOT: error
