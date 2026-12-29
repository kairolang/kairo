// An object key holds a path as the object records it, after the prefix
// maps. Two copies of one program that map their folder to one name share
// every object, debug info included, and what the second links from the store
// is what it links without one. A map to another name, or none, is another
// key for the program's own unit

// --- lit wiring -----------------------------------------------------------
// REQUIRES: default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: cp -r %S/inputs/object_store_path %t.d/a && cp -r %S/inputs/object_store_path %t.d/bbbbbbbbbbbbbbbb
// RUN: cd %t.d/a && env KAIRO_NO_CACHE=0 %kairo -g -I %t.d/a/inc %t.d/a/main.k --remap-path-prefix %t.d/a=/src --cache-dir %t.d/store -o %t.d/a.exe
// RUN: cd %t.d/bbbbbbbbbbbbbbbb && env KAIRO_NO_CACHE=0 %kairo -g -I %t.d/bbbbbbbbbbbbbbbb/inc %t.d/bbbbbbbbbbbbbbbb/main.k --remap-path-prefix %t.d/bbbbbbbbbbbbbbbb=/src --cache-dir %t.d/store -o %t.d/b.exe -v 2>&1 | %FileCheck %s --implicit-check-not='incremental: compiling'
// CHECK: incremental: reused
// CHECK: linked {{.*}}b.exe
// RUN: cd %t.d/bbbbbbbbbbbbbbbb && env KAIRO_NO_CACHE=1 %kairo -g -I %t.d/bbbbbbbbbbbbbbbb/inc %t.d/bbbbbbbbbbbbbbbb/main.k --remap-path-prefix %t.d/bbbbbbbbbbbbbbbb=/src -o %t.d/b0.exe
// A Mach-O file holds its own name and a UUID of its bytes
// RUN: %if host-linux %{ cmp %t.d/b.exe %t.d/b0.exe %}
// RUN: cd %t.d/bbbbbbbbbbbbbbbb && env KAIRO_NO_CACHE=0 %kairo -g -I %t.d/bbbbbbbbbbbbbbbb/inc %t.d/bbbbbbbbbbbbbbbb/main.k --remap-path-prefix %t.d/bbbbbbbbbbbbbbbb=/other --cache-dir %t.d/store -o %t.d/c.exe -v 2>&1 | %FileCheck %s --check-prefix=OTHER
// OTHER: incremental: compiling {{.*}}main (
// RUN: cd %t.d/bbbbbbbbbbbbbbbb && env KAIRO_NO_CACHE=0 %kairo -g -I %t.d/bbbbbbbbbbbbbbbb/inc %t.d/bbbbbbbbbbbbbbbb/main.k --cache-dir %t.d/store -o %t.d/d.exe -v 2>&1 | %FileCheck %s --check-prefix=OTHER
// RUN: rm -rf %t.d
