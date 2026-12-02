// An inline foreign block in a language the compiler does not know ("rust",
// a misspelt "ams", an empty string) is one error, S095E, pointing at
// `inline "asm"`, wherever the block stands; no S060W warning beside it.
// `inline "asm"` in `unsafe` gets no diagnostic. A missing language string
// is S060E, and its example is `inline "asm"`.

inline "rust" { fn f() {} }

fn main() -> i32 {
    unsafe { inline "rust" { nop } }
    unsafe { inline "ams" { nop } }
    unsafe { inline "" { nop } }
    unsafe { inline "asm" { nop } }
    unsafe { inline { nop } }
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only --diag-show-ids 2>&1 || true; } | %FileCheck %s --implicit-check-not="warning [" --implicit-check-not="error ["
// CHECK-NOT: S060W
// CHECK: inline_unknown_language_one_diag.k:7:1: error [S095E]: this inline foreign block's language is not part of Kairo; only 'inline "asm"' is
// CHECK: inline_unknown_language_one_diag.k:10:14: error [S095E]: this inline foreign block's language is not part of Kairo; only 'inline "asm"' is
// CHECK: inline_unknown_language_one_diag.k:11:14: error [S095E]: this inline foreign block's language is not part of Kairo; only 'inline "asm"' is
// CHECK: inline_unknown_language_one_diag.k:12:14: error [S095E]: this inline foreign block's language is not part of Kairo; only 'inline "asm"' is
// CHECK: inline_unknown_language_one_diag.k:14:14: error [S060E]: expected a language string after 'inline' (e.g. inline "asm")
// CHECK-NOT: S060W
