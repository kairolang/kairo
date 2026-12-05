// A `NAME!` written in a Kairo macro's body is read where the macro is
// used: a C macro does not travel with the Kairo macro that names it. A
// module re-exports a C macro's value as a typed `pub eval`, which any
// importer reads; the macro itself is an unknown macro in an importer that
// does not import the header, reported at that importer's use.

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: cd %S/inputs/reexport && %kairo app.k -o %t.exe
// RUN: %t.exe; test $? -eq 1
// RUN: cd %S/inputs/reexport && { %kairo app_macro.k --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: app_macro.k:4:27: error [R013E]: unknown macro 'O_CREAT_X!' (macros must be defined or imported before use)
// CHECK-NEXT: devc.k:4:22: note [I900N]: expanded from here
