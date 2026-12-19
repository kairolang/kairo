// No attribute applies to an import: a known name written before one is
// SC143E, with a fix-it that removes it, like a class-only attribute on a
// function. A name nothing knows stays SC145E, and the same attribute on a
// function is accepted.

@deprecated import std::io::println
@align(8) import std::io::print
@no_warn(SC146W) import std::io::eprintln
@bogus import std::io::eprint

@deprecated
fn old() -> i32 { return 1 }

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// XFAIL until the preprocessor keeps an attribute written before a top-level
// import: the import is gone before the check runs, so the attribute lands on
// the next declaration. When it XPASSes, delete the XFAIL.
// XFAIL: *
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="warning [" --implicit-check-not="error ["
// CHECK: attr_on_import.k:6:1: error [SC143E]: '@deprecated' does not apply to an import
// CHECK-NEXT: fix-it:"{{.*}}attr_on_import.k":{6:1-6:13}:""
// CHECK: attr_on_import.k:7:1: error [SC143E]: '@align' does not apply to an import
// CHECK: attr_on_import.k:8:1: error [SC143E]: '@no_warn' does not apply to an import
// CHECK: attr_on_import.k:9:1: error [SC145E]: unknown attribute '@bogus'
