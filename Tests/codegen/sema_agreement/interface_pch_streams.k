// The interface PCH is one parse of a stream per TU, and the Sema agreement
// pass compares every call of every stream with its own record: two files that
// use the library's functions for different number types have no finding.
//
// inputs/pch_streams: small.k reads a u8 and large.k a u64, whose functions
// come from two neighboring lines of one library file

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
//
// RUN: rm -rf %t.d && mkdir -p %t.d && cp -r %S/inputs/pch_streams %t.d/s
// RUN: rm -f %t.exe
// RUN: cd %t.d && %kairo -I %t.d/s %t.d/s/main.k -o %t.exe -fsema-agreement --sema-agreement-summary --interface-pch=on --cache-dir %t.d/c 2>&1 | %FileCheck %s --implicit-check-not=I012W
// CHECK: kairo: sema agreement: 0 finding(s)
// RUN: %t.exe | %FileCheck %s --check-prefix=OUT
// OUT: 12 7
// OUT-NEXT: 300 9
