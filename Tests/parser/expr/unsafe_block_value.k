// `unsafe { e }` in expression position is a one-element set literal, not an
// unsafe block (unsafe.mdx, "unsafe as an expression"): S073E, with the
// fix-it that spells the expression form `unsafe (e)`.

fn read(p: unsafe *i32) -> i32 = unsafe { *p }

fn read_fixed(p: unsafe *i32) -> i32 = unsafe (*p)

fn main() -> i32 {
    var x: i32 = 4
    var p: unsafe *i32
    unsafe { p = &x as unsafe *i32 }
    return read_fixed(p)
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG
// DIAG: unsafe_block_value.k:5:41: error [S073E]: 'unsafe { e }' in an expression is a set literal; the expression form is 'unsafe (e)'
// DIAG-NEXT: fix-it:"{{.*}}unsafe_block_value.k":{5:41-5:42}:"("
// DIAG-NEXT: fix-it:"{{.*}}unsafe_block_value.k":{5:46-5:47}:")"
// DIAG-NOT: error
