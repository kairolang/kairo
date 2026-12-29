// Every object key holds the compiler's build id, so another compiler never
// reads the objects this one stored, whatever its version says. The second
// compiler is a copy of the one under test whose embedded build id differs
// (the same code, another build), run with the same roots and flags: it
// compiles every builtin unit again, into a store directory of its own
// beside the first.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell
// REQUIRES: default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: python3 %S/inputs/object_store/store.py clone %kairo_bin %t.d/tree
// RUN: env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/store %kairo %s -o %t.d/a
// RUN: set -- %kairo && shift && env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/store %t.d/tree/bin/kairo "$@" %s -o %t.d/b -v 2>&1 | %FileCheck %s --implicit-check-not='incremental: reused'
// CHECK: incremental: compiling builtin::
// CHECK: linked {{.*}}b
// RUN: %t.d/b
// RUN: python3 %S/inputs/object_store/store.py count '%t.d/store/kairo-cache-v*/*/objects' 2
// Windows can still hold the program that just ran, and refuses to remove it
// RUN: %if !system-windows %{ rm -rf %t.d %}
