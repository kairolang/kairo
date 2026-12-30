// Two copies of one program share a store, each with its folder mapped to one
// name. The second differs in one header: the units that reach the header
// compile, the one that does not is reused, and the program has the second
// copy's value. With a changed option every unit compiles

// --- lit wiring -----------------------------------------------------------
// REQUIRES: default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: cp -r %S/inputs/object_store_two_units %t.d/a && cp -r %S/inputs/object_store_two_units %t.d/bbbbbbbbbbbbbbbb
// RUN: sed -i.bak s/40/60/ %t.d/bbbbbbbbbbbbbbbb/inc/h.h
// RUN: cd %t.d/a && env KAIRO_NO_CACHE=0 %kairo -g -I %t.d/a/inc %t.d/a/main.k --remap-path-prefix %t.d/a=/src --cache-dir %t.d/store -o %t.d/a.exe
// RUN: %t.d/a.exe; test $? -eq 42
// RUN: cd %t.d/bbbbbbbbbbbbbbbb && env KAIRO_NO_CACHE=0 %kairo -g -I %t.d/bbbbbbbbbbbbbbbb/inc %t.d/bbbbbbbbbbbbbbbb/main.k --remap-path-prefix %t.d/bbbbbbbbbbbbbbbb=/src --cache-dir %t.d/store -o %t.d/b.exe -v > %t.d/b.log 2>&1
// RUN: %t.d/b.exe; test $? -eq 62
// RUN: grep 'incremental: ' %t.d/b.log | %FileCheck %s --implicit-check-not='incremental: compiling'
// CHECK-DAG: incremental: compiling withh (changed: headers)
// CHECK-DAG: incremental: compiling main (changed: headers)
// CHECK-DAG: incremental: reused lone
// RUN: cd %t.d/bbbbbbbbbbbbbbbb && env KAIRO_NO_CACHE=0 %kairo -g -O1 -I %t.d/bbbbbbbbbbbbbbbb/inc %t.d/bbbbbbbbbbbbbbbb/main.k --remap-path-prefix %t.d/bbbbbbbbbbbbbbbb=/src --cache-dir %t.d/store -o %t.d/c.exe -v > %t.d/c.log 2>&1
// RUN: grep 'incremental: ' %t.d/c.log | %FileCheck %s --check-prefix=FLAG --implicit-check-not='incremental: reused'
// FLAG: incremental: compiling lone (
// RUN: rm -rf %t.d
