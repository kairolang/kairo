// Every std::ctypes name is, on every target, the Kairo type a C
// declaration of that C type imports as: `ctypes::long` is i64 where C's
// `long` is 64 bits and i32 where it is 32 (Windows, 32-bit targets), and
// `ctypes::longdouble` is f80, f64 or f128 as C's `long double` is x87,
// binary64 or binary128. Kairo's own i64 stays 64 bits everywhere.
//
// Each pair is two-sided: `x -> imported` refuses an import narrower than
// x, `imported -> ctypes` one wider or of the other signedness, so both
// lines type only when the two are one type.

import std::ctypes

ffi "c" import "ctypes_agree_targets.h"

fn ints(sc: ctypes::schar, uc: ctypes::uchar, s: ctypes::short, us: ctypes::ushort,
        i: ctypes::int, ui: ctypes::uint, l: ctypes::long, ul: ctypes::ulong,
        ll: ctypes::longlong, ull: ctypes::ulonglong) {
    var a: ka_schar = sc;      var a2: ctypes::schar = a
    var b: ka_uchar = uc;      var b2: ctypes::uchar = b
    var c: ka_short = s;       var c2: ctypes::short = c
    var d: ka_ushort = us;     var d2: ctypes::ushort = d
    var e: ka_int = i;         var e2: ctypes::int = e
    var f: ka_uint = ui;       var f2: ctypes::uint = f
    var g: ka_long = l;        var g2: ctypes::long = g
    var h: ka_ulong = ul;      var h2: ctypes::ulong = h
    var j: ka_longlong = ll;   var j2: ctypes::longlong = j
    var k: ka_ulonglong = ull; var k2: ctypes::ulonglong = k
}

fn floats(f: ctypes::float, d: ctypes::double, ld: ctypes::longdouble) {
    var a: ka_float = f;       var a2: ctypes::float = a
    var b: ka_double = d;      var b2: ctypes::double = b
    var c: ka_longdouble = ld; var c2: ctypes::longdouble = c
}

fn sizes(z: ctypes::size_t, p: ctypes::ptrdiff_t, ip: ctypes::intptr_t, up: ctypes::uintptr_t, sz: ctypes::ssize_t) {
    var a: ka_size = z;     var a2: ctypes::size_t = a
    var b: ka_ptrdiff = p;  var b2: ctypes::ptrdiff_t = b
    var c: ka_intptr = ip;  var c2: ctypes::intptr_t = c
    var d: ka_uintptr = up; var d2: ctypes::uintptr_t = d
    var e: isize = sz;      var e2: ctypes::ssize_t = e
}

// i64 is 64 bits where C's `long` is 32: never ctypes::long there.
fn fixed(x: i64) -> ctypes::longlong {
    return x
}

// --- lit wiring -----------------------------------------------------------
// One type check per target, each against that target's C headers; a target
// whose sysroot is not here is skipped.
// REQUIRES: sysroot-x86_64-linux-gnu
// RUN: %kairo %s --type-check-only --target=x86_64-unknown-linux-gnu
// RUN: %if sysroot-i686-linux-gnu %{ %kairo %s --type-check-only --target=i686-unknown-linux-gnu %}
// RUN: %if sysroot-aarch64-linux-gnu %{ %kairo %s --type-check-only --target=aarch64-unknown-linux-gnu %}
// RUN: %if sysroot-x86_64-windows-gnu %{ %kairo %s --type-check-only --target=x86_64-w64-windows-gnu %}
// RUN: %if sysroot-i686-windows-gnu %{ %kairo %s --type-check-only --target=i686-w64-windows-gnu %}
// RUN: %if sysroot-x86_64-windows-msvc %{ %kairo %s --type-check-only --target=x86_64-pc-windows-msvc %}
// RUN: %if sysroot-arm64-macosx %{ %kairo %s --type-check-only --target=arm64-apple-macosx11.0 %}
