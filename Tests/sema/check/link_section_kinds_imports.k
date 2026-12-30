// An imported function placed in a section is declared there by whoever uses
// it, so a variable of that section in the using file is an error.

import sec_lib

@link_section(".lib_fn")
var v: i32 = 1

@link_section(".lib_generic")
var w: i32 = 1

fn main() -> i32 {
    return sec_lib::placed() + sec_lib::placed_generic(v) + w - 3
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --target=x86_64-linux-musl -I %S/inputs/link_section_kinds --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: link_section_kinds_imports.k:6:1: error [SC144E]: section '.lib_fn' cannot hold both a function and a variable
// CHECK-DAG: link_section_kinds_imports.k:9:1: error [SC144E]: section '.lib_generic' cannot hold both a function and a variable
