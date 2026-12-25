// `@unwind(never)` in an alias of a `fn` type of another file stays with an
// `ffi "c"` function's parameter: this file does not spell the attribute's words.

import self::quiet

type Outer = quiet::Quiet

ffi "c" fn hand(f: Outer) -> i32 {
    return unsafe f(1)
}

fn take(raw: unsafe fn(i32) -> i32) {
    hand(raw)
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: main.k:13:{{[0-9]+}}: error [SC063E]: no matching overload for call to 'hand'
