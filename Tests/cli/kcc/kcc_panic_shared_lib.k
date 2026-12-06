// A C++ host linked against a Kairo shared library finds the library's panic
// sites. The library (this file) is built --shared with its header
// (--emit-headers); the host (inputs/panic_shared/host.cc) links it and
// reads site() and what() of results the library returns. Each link unit's
// site table is registered when the unit is loaded, so the host's lookup
// sees the library's table beside its own. A second library
// (inputs/panic_shared/other.k) is dlopen'd and dlclose'd: its table is
// taken off at unload, and a lookup after that still runs.
// Line and column numbers below are pinned by the checks.

pub struct Plain { var n: i32 }

pub struct Loud {
    var code: i32
    fn op panic (const self) -> string { return "loud failure" }
}

pub fn check(k: i32) panic(Plain) {
    if k < 0 { panic Plain { n: k } }
}

pub fn load(k: i32) panic(Loud) -> i32 {
    if k == 0 { panic Loud { code: 7 } }
    return k * 2
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d/lib && cd %t.d
// RUN: %kairo %s -I %S --shared -o %t.d/lib/libpsl.so --emit-headers %t.d/h --cache-dir %t.d/c1
// RUN: %kairo %S/inputs/panic_shared/other.k --shared -o %t.d/lib/libpsother.so --cache-dir %t.d/c2
// RUN: %kcc %S/inputs/panic_shared/host.cc -I %t.d/h -L %t.d/lib -lpsl -ldl -Wl,-rpath,%t.d/lib -o %t.d/app
// RUN: %t.d/app %t.d/lib/libpsother.so | %FileCheck %s --match-full-lines
// CHECK:      ok 0 site {{.*}}kcc_panic_shared_lib.k:19:16
// CHECK-NEXT: what: Plain at {{.*}}kcc_panic_shared_lib.k:19:16
// CHECK-NEXT: what: loud failure [Loud at {{.*}}kcc_panic_shared_lib.k:23:17]
// CHECK-NEXT: value 8
// CHECK-NEXT: dlopen 1
// CHECK-NEXT: after dlclose site {{.*}}kcc_panic_shared_lib.k:19:16
// CHECK-EMPTY:
// the host loads the library with dlopen and links with -ldl and an rpath: POSIX only
// UNSUPPORTED: host-windows
