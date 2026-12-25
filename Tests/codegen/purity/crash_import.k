// A function that can crash passes that on to its callers in other files, and
// a `const` function may still call it. The fixture is inputs/crash_import/.

// --- lit wiring -----------------------------------------------------------
// RUN: cd %S/inputs/crash_import && { %kairo main.k -finfer-purity --print-ir 2>&1 || true; } | %FileCheck %s --check-prefix=YES --implicit-check-not="error ["
// YES-DAG: ((const)) signed int {{(ops::)?}}add(
// YES-DAG: ((const)) signed int w_add(
// RUN: cd %S/inputs/crash_import && { %kairo main.k -finfer-purity --print-ir 2>&1 || true; } | %FileCheck %s --check-prefix=NO
// NO-NOT: (({{const|pure}})) signed int {{.*}}{{div|div_twice|w_div|w_mid}}(
// NO: w_add(
// NO-NOT: (({{const|pure}})) signed int {{.*}}{{div|div_twice|w_div|w_mid}}(

// REQUIRES: clang
// RUN: rm -f %t.exe %t.o2.exe
// RUN: rm -rf %t.d
// RUN: cd %S/inputs/crash_import && %kairo main.k -o %t.exe --cache-dir %t.d/o0
// RUN: not --crash %t.exe 2>&1 | %FileCheck %s --implicit-check-not=after
// RUN: cd %S/inputs/crash_import && %kairo main.k -O2 -o %t.o2.exe --cache-dir %t.d/o2
// RUN: not --crash %t.o2.exe 2>&1 | %FileCheck %s --implicit-check-not=after
// CHECK: before
// CHECK: division by zero
