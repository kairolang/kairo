// An ffi language other than c or c++ is one error, S064E, on a declaration
// and on a block, with no inline-block warning (S060W) beside it. A known
// language gets neither.

ffi "rust" fn ext_f() -> i32

ffi "zig" {
    fn ext_g() -> i32
}

ffi "c" fn ext_h() -> i32

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="warning ["
// CHECK: ffi_unknown_language_one_diag.k:5:1: error [S064E]: unsupported FFI language, expected 'c' or 'c++'
// CHECK: ffi_unknown_language_one_diag.k:7:1: error [S064E]: unsupported FFI language, expected 'c' or 'c++'
