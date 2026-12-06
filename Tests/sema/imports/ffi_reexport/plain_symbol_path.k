// A symbol path does not walk into the header of an ffi import that has no
// `pub` or `prot`: the import is the file's own.
import plainkos::kos::f

fn use() -> i32 { return f() }

// --- lit wiring -----------------------------------------------------------
// RUN: cd %S && { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: plain_symbol_path.k:3:18: error [R015E]: 'kos' is not declared in module 'plainkos'
