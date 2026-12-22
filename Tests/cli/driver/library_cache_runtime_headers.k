// The Kairo library's manifest stamps every header the runtime's sources
// include, those no Kairo file imports too, so an edited one rebuilds the
// library.
fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: default-sysroot
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: env KAIRO_NO_CACHE=0 %kairo %s -c --emit-scope=inputs -o %t.d/main.o
// RUN: env KAIRO_NO_CACHE=0 env KAIRO_CACHE_DIR=%t.d/cache %kairo %t.d/main.o --kairo-lib -o %t.exe
// The second build takes the runtime's objects from the cache and reads no
// header.
// RUN: rm -rf %t.d/cache/lib && rm -f %t.exe
// RUN: env KAIRO_NO_CACHE=0 env KAIRO_CACHE_DIR=%t.d/cache %kairo %t.d/main.o --kairo-lib -o %t.exe
// RUN: cat %t.d/cache/lib/*/manifest | %FileCheck %s
// CHECK-DAG: rt/fmt_impl.h
// CHECK-DAG: rt/heap_lock.h
