// The per-list half of consistency.k: each file's Sema reads its own header
// list, so f1 reads buf.h without BIG (buf_s is 16 bytes) and f2 with it (64
// bytes). The program is compiled with one definition of each C entity, so
// one header read two ways by two files is R077E at type check, with notes
// at the other definition and at BIG.

// --- lit wiring -----------------------------------------------------------
// RUN: cd %S/inputs/consistency && { %kairo main.k --type-check-only -fno-shared-header-set 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: buf.h:{{[47]}}:16: error [R077E]: 'buf_s' is defined differently by two header lists of this program: 'buf.h' is read under other macros by each, and the program is compiled with one definition
// CHECK-NEXT: buf.h:{{[47]}}:16: note [R077N]: and this way for another; import the same headers before 'buf.h' in every file that imports it
// CHECK-NEXT: big.h:2:9: note [R077N]: this macro is defined differently for the two header lists
