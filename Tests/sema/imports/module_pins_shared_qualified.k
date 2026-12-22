// A module several files pin, named by its full path with no import of it,
// reaches every file of the module, as `import clang::basic` does:
// inputs/module_pins_shared/qualified.k names clang::basic::Span as a type
// and as a call, and calls clang::basic::from_b, all three declared in
// basic_b.k, while the path resolves to basic_a.k first.

// --- lit wiring -----------------------------------------------------------
// RUN: cd %S/inputs/module_pins_shared && %kairo qualified.k --type-check-only 2>&1 | %FileCheck %s --allow-empty --check-prefix=DIAG
// DIAG-NOT: error
//
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: rm -f %t.exe
// RUN: cd %S/inputs/module_pins_shared && %kairo qualified.k -o %t.exe --cache-dir %t.d/cache
// RUN: %t.exe | %FileCheck %s --check-prefix=OUT
// OUT: 42
