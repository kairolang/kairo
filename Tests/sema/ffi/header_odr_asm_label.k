// One function declared with one signature and two symbols: r.h gives `rfun`
// the asm label "rfun64" when BIG is defined before it, as glibc's
// __REDIRECT does under _FILE_OFFSET_BITS, and none when not. b.k defines
// BIG first, s.k imports r.h alone. A call binds the label, so with one
// parse per list the two readings are two definitions: R077E. With one
// shared header set there is one reading and nothing to compare.
// --- lit wiring -----------------------------------------------------------
// RUN: cd %S/inputs/header_odr_asm_label && { %kairo main.k --type-check-only -fno-shared-header-set 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// RUN: cd %S/inputs/header_odr_asm_label && %kairo main.k --type-check-only 2>&1 | %FileCheck %s --check-prefix=OK --allow-empty
// CHECK: r.h:{{[35]}}:12: error [R077E]: 'rfun' is defined differently by two header lists of this program
// CHECK-NEXT: r.h:{{[35]}}:12: note [R077N]: and this way for another
// CHECK-NEXT: big.h:2:9: note [R077N]: this macro is defined differently for the two header lists
// OK-NOT: error
