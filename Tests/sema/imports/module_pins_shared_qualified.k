// A library's module that several files pin, named by its full path with no
// import of it, reaches every file of the module, as `import geo::basic`
// does: inputs/module_pins_shared_lib/main.k names geo::basic::Span as a type
// and as a call, and calls geo::basic::from_b, all declared in basic_b.k,
// while the path resolves to basic_a.k first. A pinned module outside every
// library needs the import, as any module of a search directory does.

// --- lit wiring -----------------------------------------------------------
// RUN: cd %S/inputs/module_pins_shared_lib && %kairo main.k --type-check-only 2>&1 | %FileCheck %s --allow-empty --check-prefix=DIAG
// DIAG-NOT: error [
//
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: rm -f %t.exe
// RUN: cd %S/inputs/module_pins_shared_lib && %kairo main.k -o %t.exe --cache-dir %t.d/cache
// RUN: %t.exe | %FileCheck %s --check-prefix=OUT
// OUT: 42
