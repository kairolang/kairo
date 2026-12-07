// An `ffi "c" { ... }` block groups top-level declarations, each stamped
// with the block's linkage (imports.mdx, FFI Linkage Declarations). Codegen
// does not emit the block itself (no body of its own); its functions are
// declared as if each
// had been written with its own `ffi "c"`, and calls reach libc.

import std::ctypes

ffi "c" {
    fn abs(x: i32) -> i32
    fn labs(x: ctypes::long) -> ctypes::long
}

fn main() -> i32 {
    return abs(-3) + (labs(-4) as i32)   // exit 7
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe && rm -rf %t.d
// `long` is i32 where it is 32 bits (Windows), so the cast below is redundant there.
// RUN: { %kairo %s -A SC031W -o %t.exe --cache-dir %t.d 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}
// RUN: %t.exe; test $? -eq 7
