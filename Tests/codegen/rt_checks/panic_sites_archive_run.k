// An archive that brings its own copy of Lib/rt/panic_sites.c, as a member or in
// one linked with -r, still leaves the program one list of tables: a panic
// raised in it and one raised in a shared library are both found there.
//
// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, default-sysroot, llvm-ar, host-linux
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: cp %S/inputs/unload_lib.k %t.d/libhost.k && cp %S/inputs/unload_lib.k %t.d/libarch.k
// RUN: cd %t.d && %kairo libhost.k --shared -o libhost.so --emit-headers=h --cache-dir c
// RUN: cd %t.d && %kairo libarch.k -c --emit-scope=inputs -o arch.o --emit-headers=h --cache-dir c
// RUN: %kcc -c %S/../../../Lib/rt/panic_sites.c -o %t.d/panic_sites.o
// RUN: cd %t.d && env KAIRO_NO_CACHE=0 %kcc -nostdlib -no-pie -Wl,-r arch.o panic_sites.o -o arch.r.o
// RUN: cd %t.d && %llvm-ar rcs members.a arch.o panic_sites.o && %llvm-ar rcs linked.a arch.r.o
// DEFINE: %{link} = cd %t.d && rm -f app && env KAIRO_NO_CACHE=0 %kcc -std=c++23 -I h %S/inputs/sites_archive.cc -Wl,-rpath,%t.d -o app
// RUN: %{link} members.a libhost.so && %t.d/app | %FileCheck %s
// RUN: %{link} libhost.so members.a && %t.d/app | %FileCheck %s
// RUN: %{link} linked.a libhost.so && %t.d/app | %FileCheck %s
// RUN: %{link} libhost.so linked.a && %t.d/app | %FileCheck %s
//
// CHECK: library: libhost.k:4
// CHECK-NEXT: archive: libarch.k:4
