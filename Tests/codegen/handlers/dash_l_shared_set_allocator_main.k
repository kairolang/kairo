// A Kairo `main` is one whatever its file was compiled with: with
// --global-allocator-set, and no allocator of its own, its object has no
// allocator record. rt/check_fail.c's object is an object of the link, before
// the program's own, as for any Kairo `main` beside a shared library that has
// the checks' functions too.

fn main() { }

// CHECK: {{ld.lld .*[^b] '<kairo-library>/check_fail\.o' .*\.o .*-lshared}}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, default-sysroot, host-linux
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %S/inputs/dash_l_shared.k --shared -o %t.d/libshared.so --cache-dir %t.d/c
// RUN: %kairo %s -c --emit-scope=inputs --global-allocator-set -o %t.d/main.o --cache-dir %t.d/c
// RUN: env KAIRO_NO_CACHE=0 %kcc '-###' %t.d/main.o -L %t.d -lshared 2>&1 | %FileCheck %s
