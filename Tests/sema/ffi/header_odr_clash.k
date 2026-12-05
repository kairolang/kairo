// One header read two ways by two Kairo files of a program: shape.h defines
// a struct, a function, an enum and a typedef one way when WIDE is defined
// before it and another way when not. g1.k imports shape.h alone, g2.k
// imports wide.h first. Every object of the program is compiled against one
// parse of its headers, where `#pragma once` reads shape.h once, so the two
// files' header lists must agree on each entity: R077E at each, with a note
// at the other definition and one at the macro that differs. Checked with
// one parse per list (main.k under -fno-shared-header-set) and with a
// guarded import, which keeps its own parse in the shared header set
// (guarded_main.k). Identical definitions (ok_main.k) are no error, and
// with one header set (main.k, shared) there is nothing to compare.
// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d
// RUN: cd %S/inputs/header_odr && { %kairo main.k --type-check-only -fno-shared-header-set 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// RUN: cd %S/inputs/header_odr && { %kairo guarded_main.k --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: shape.h:{{[38]}}:8: error [R077E]: 'pt' is defined differently by two header lists of this program: 'shape.h' is read under other macros by each, and the program is compiled with one definition
// CHECK-NEXT: shape.h:{{[38]}}:8: note [R077N]: and this way for another; import the same headers before 'shape.h' in every file that imports it
// CHECK-NEXT: wide.h:2:9: note [R077N]: this macro is defined differently for the two header lists
// CHECK: shape.h:{{[49]}}:{{[56]}}: error [R077E]: 'scale' is defined differently by two header lists
// CHECK-NEXT: shape.h:{{[49]}}:{{[56]}}: note [R077N]: and this way for another
// CHECK-NEXT: wide.h:2:9: note [R077N]: this macro is defined differently
// CHECK: shape.h:{{5|10}}:6: error [R077E]: 'mode' is defined differently by two header lists
// CHECK-NEXT: shape.h:{{5|10}}:6: note [R077N]: and this way for another
// CHECK-NEXT: wide.h:2:9: note [R077N]: this macro is defined differently
// CHECK: shape.h:{{6:14|11:13}}: error [R077E]: 'count_t' is defined differently by two header lists
// CHECK-NEXT: shape.h:{{6:14|11:13}}: note [R077N]: and this way for another
// CHECK-NEXT: wide.h:2:9: note [R077N]: this macro is defined differently
//
// A full build reports each once, before any object is compiled.
// RUN: cd %S/inputs/header_odr && { %kairo main.k -o %t.exe -fno-shared-header-set --cache-dir %t.d 2>&1 || true; } | grep -c 'error \[R077E\]' | %FileCheck %s --check-prefix=COUNT
// COUNT: {{^4$}}
//
// RUN: cd %S/inputs/header_odr && %kairo ok_main.k --type-check-only -fno-shared-header-set 2>&1 | %FileCheck %s --check-prefix=OK --allow-empty
// RUN: cd %S/inputs/header_odr && %kairo main.k --type-check-only 2>&1 | %FileCheck %s --check-prefix=OK --allow-empty
// OK-NOT: error
