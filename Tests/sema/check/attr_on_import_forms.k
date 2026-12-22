// An attribute before an import is SC143E in every written form: before
// `pub`, stacked, on its own line, before an `ffi` import, and `@unchecked`,
// which belongs before an `eval if` alone. None reaches the declaration that
// follows, so the call of `plain` is not deprecated.

@deprecated pub import std::io::println
@unchecked import std::io::print
@deprecated("why")
@align(8)
import std::io::eprintln
@packed ffi "c" import "stdlib.h"
@deprecated import std::io::eprint

fn plain() -> i32 {
    return 0
}

fn main() -> i32 {
    return plain()
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="warning [" --implicit-check-not="error ["
// CHECK: attr_on_import_forms.k:6:1: error [SC143E]: '@deprecated' does not apply to an import
// CHECK: attr_on_import_forms.k:7:1: error [SC143E]: '@unchecked' does not apply to an import
// CHECK: attr_on_import_forms.k:8:1: error [SC143E]: '@deprecated' does not apply to an import
// CHECK: attr_on_import_forms.k:9:1: error [SC143E]: '@align' does not apply to an import
// CHECK: attr_on_import_forms.k:11:1: error [SC143E]: '@packed' does not apply to an import
// CHECK: attr_on_import_forms.k:12:1: error [SC143E]: '@deprecated' does not apply to an import
