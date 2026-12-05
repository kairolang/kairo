// A value written with a std::ctypes name is that C type to C++, so among
// imported overloads it takes that C type's overload, as a C++ caller with
// a variable of that type does: `ctypes::longlong` takes `g(long long)` on
// 64-bit Linux, where i64 is `long`, and `ctypes::long` takes `g(long)` on
// Darwin, where i64 is `long long`. The written type is read off a
// variable, a parameter, a field, a cast and a user alias of the name. A
// plain f64 still takes `double` where `long double` is binary64.

ffi "c++" import "ctypes_overload_twins.h"

import std::ctypes

type Wide = ctypes::longlong

struct Holder {
    var big: ctypes::longlong = 5
}

fn by_param(x: ctypes::longlong) -> LL {
    return g(x)
}

fn main() -> i32 {
    var d:    f64                = 1.5
    var _d:   D                  = f(d)
    var ld:   ctypes::longdouble = 1.5
    var _ld:  LD                 = f(ld)
    var l:    ctypes::long       = 3
    var _l:   L                  = g(l)
    var ll:   ctypes::longlong   = 3
    var _ll:  LL                 = g(ll)
    var _p:   LL                 = by_param(4)
    var hd                       = Holder()
    var _f:   LL                 = g(hd.big)
    var w:    Wide               = 6
    var _w:   LL                 = g(w)
    var n:    i32                = 7
    var _c:   LL                 = g(n as ctypes::longlong)
    var ul:   ctypes::ulong      = 3
    var _ul:  UL                 = h(ul)
    var ull:  ctypes::ulonglong  = 3
    var _ull: ULL                = h(ull)
    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d && rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --check-prefix=OUT
// OUT:      double
// OUT-NEXT: long double
// OUT-NEXT: long
// OUT-NEXT: long long
// OUT-NEXT: long long
// OUT-NEXT: long long
// OUT-NEXT: long long
// OUT-NEXT: long long
// OUT-NEXT: unsigned long
// OUT-NEXT: unsigned long long
// RUN: { %kairo %s --target=arm64-apple-macosx11.0 --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// RUN: { %kairo %s --target=x86_64-windows-msvc --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// RUN: { %kairo %s --target=aarch64-windows-gnu --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// RUN: rm -rf %t.o.d && %kairo %s --target=arm64-apple-macosx11.0 -c -o %t.o --cache-dir %t.o.d 2>&1 | %FileCheck %s --check-prefix=DIAG --allow-empty
// RUN: rm -rf %t.w.d && %kairo %s --target=x86_64-windows-msvc -c -o %t.w.o --cache-dir %t.w.d 2>&1 | %FileCheck %s --check-prefix=DIAG --allow-empty
// REQUIRES: sysroot-arm64-macosx, sysroot-aarch64-windows-gnu, sysroot-x86_64-windows-msvc
// DIAG-NOT: error
