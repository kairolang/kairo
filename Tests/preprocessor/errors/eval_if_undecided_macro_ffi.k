// In a file with an ffi import, `defined!` of a name that is no Kairo macro
// and no -D name is decided only once the headers are read, since a header
// may define it: a `macro` under it is S109E, with a note at the
// `defined!`. The import counts wherever it stands in the file, below the
// condition too. With -D SIZE=<n> the condition is decided and the
// fallback is dropped.

eval if !defined!(SIZE) {
    macro SIZE! { 64 }
}

ffi "c" import "stdio.h"

fn main() -> i32 { return SIZE! }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: eval_if_undecided_macro_ffi.k:9:11: error [S109E]: macro 'SIZE!' is defined in an 'eval if' branch that is decided only after macros are expanded
// CHECK-NEXT: eval_if_undecided_macro_ffi.k:8:10: note [S109N]: no Kairo macro has this name, and a header this file imports with ffi may define it: the condition is decided after macros are expanded

// RUN: { %kairo %s --type-check-only -D SIZE=128 2>&1 || true; } | %FileCheck %s --check-prefix=SIZED --allow-empty
// SIZED-NOT: {{error|warning}}
