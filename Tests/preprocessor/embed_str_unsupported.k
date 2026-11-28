// `embed_str!` does not read its file yet: a use is reported as not yet
// supported (SC116E) at the macro, and the compile stops there instead of
// crashing in code generation, whether or not the file exists, and with
// the token dump on.

fn main() -> i32 {
    var s = embed_str!("embed_str_unsupported.k")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// RUN: { %kairo %s -o %t.exe 2>&1 || true; } | %FileCheck %s
// RUN: { %kairo --print-tokens %s -o %t.exe 2>&1 >/dev/null || true; } | %FileCheck %s
// RUN: not %kairo %s --type-check-only
// CHECK: embed_str_unsupported.k:7:13: error [SC116E]: 'embed_str!' is not yet supported
// CHECK-NOT: PLEASE submit a bug report
