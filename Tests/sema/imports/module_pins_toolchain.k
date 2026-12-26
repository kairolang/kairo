// Only a file of one of the compiler's own libraries (builtin, std, os, sys)
// pins a path under its name. In a file of the program such a pin is an error;
// a file that no import reaches stops no build.

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d && mkdir -p %t.d/p/deep %t.d/p/os
// RUN: printf '// a comment\nmodule std::mine\n\npub fn a() -> i32 { return 0 }\n' > %t.d/p/deep/mine.k
// RUN: printf 'module once::only\n\npub fn a() -> i32 { return 0 }\n' > %t.d/p/deep/a.k
//
// RUN: cd %t.d/p && { %kairo deep/mine.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=PIN
// PIN: mine.k:2:1: error [R064E]: `module std::mine` is under 'std', one of the compiler's own libraries, and only a file of that library pins such a path; name the module something else, or remove the pin
// PIN-NOT: error [
//
// The search for another module meets the file, which is no part of the program.
// RUN: printf 'import once::only\n\nfn main() -> i32 { return only::a() }\n' > %t.d/p/met.k
// RUN: cd %t.d/p && %kairo met.k --type-check-only
//
// The file has the module path of its place, so an import of it by that path
// finds it, and the pin is its one error.
// RUN: printf 'import deep::mine\n\nfn main() -> i32 { return mine::a() }\n' > %t.d/p/place.k
// RUN: cd %t.d/p && { %kairo place.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=PIN
//
// RUN: printf 'import std::mine\n\nfn main() -> i32 { return mine::a() }\n' > %t.d/p/lib.k
// RUN: cd %t.d/p && { %kairo lib.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=LIB
// LIB: lib.k:1:13: error [R015E]: 'mine' is not declared in module 'std'
// LIB: '{{.*}}mine.k' pins module 'std::mine', but 'std' is one of the compiler's own libraries, and only a file of that library pins a path under it
//
// RUN: printf 'module std::geo::mine\n\npub fn a() -> i32 { return 0 }\n' > %t.d/p/deep/geo.k
// RUN: printf 'import std::geo::mine\n\nfn main() -> i32 { return mine::a() }\n' > %t.d/p/long.k
// RUN: cd %t.d/p && { %kairo long.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=LONG
// LONG: long.k:1:13: error [R015E]: 'geo' is not declared in module 'std'
// LONG: '{{.*}}geo.k' pins module 'std::geo::mine', but 'std' is one of the compiler's own libraries, and only a file of that library pins a path under it
//
// The full name of the library is no way around it.
// RUN: printf 'module kairo::std::full\n\npub fn a() -> i32 { return 0 }\n' > %t.d/p/full.k
// RUN: cd %t.d/p && { %kairo full.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=FULL
// FULL: full.k:1:1: error [R064E]: `module kairo::std::full` is under 'std', one of the compiler's own libraries
//
// A file that lies where such a path leads is found by it, with no pin.
// RUN: printf 'import os::thing\n\nfn main() -> i32 { return thing::a() }\n' > %t.d/p/use.k
// RUN: printf 'pub fn a() -> i32 { return 0 }\n' > %t.d/p/os/thing.k
// RUN: cd %t.d/p && %kairo use.k --type-check-only
// RUN: printf 'module os::thing\n\npub fn a() -> i32 { return 0 }\n' > %t.d/p/os/thing.k
// RUN: cd %t.d/p && { %kairo use.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=PLACE
// PLACE: thing.k:1:1: error [R064E]: `module os::thing` is under 'os', one of the compiler's own libraries
// PLACE-NOT: error [
//
// A name that only begins alike is no library's.
// RUN: printf 'module standard::mine\n\npub fn a() -> i32 { return 0 }\n' > %t.d/p/full.k
// RUN: cd %t.d/p && %kairo full.k --type-check-only
