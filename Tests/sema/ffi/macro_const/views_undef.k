// A header another file imports undefines a macro after the definition this
// file reads, in a header set the files share: the use reads its own
// header's definition, with a warning naming the #undef. Per list, f1's set
// never parses b.h, so nothing is said. The program exits 1 + 1.

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: cd %S/inputs/views_undef && { %kairo main.k -o %t.exe 2>&1 || true; } | %FileCheck %s --check-prefix=SHARED --implicit-check-not="error [" --implicit-check-not="warning ["
// RUN: %t.exe; test $? -eq 2
// RUN: cd %S/inputs/views_undef && { %kairo main.k --type-check-only -fno-shared-header-set 2>&1 || true; } | %FileCheck %s --check-prefix=LIST --allow-empty --implicit-check-not="error [" --implicit-check-not="warning ["
// SHARED: f1.k:3:34: warning [R001W]: 'MODE' is undefined in 'b.h', which this file does not import; using the definition in 'a.h'
// SHARED-NEXT: b.h:2:8: note [R001N]: 'MODE' is undefined here
// SHARED-NEXT: a.h:2:9: note [R001N]: the definition used
// LIST-NOT: R001W
