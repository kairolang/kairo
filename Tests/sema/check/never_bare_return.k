// A bare `return` in a function or closure written `-> !` is SC049E, as a
// `return` with a value is. A `-> void` function may return bare.

fn quit() -> ! { while true { } }

fn bare() -> ! { return }

fn valued() -> ! { return 1 }

fn plain() -> void { return }

fn <T> generic(x: T) -> ! { return }

fn inferred() -> ! { generic(1) }

fn main() -> i32 {
    var c = fn () -> ! { return }
    var ok = fn () -> void { return }
    plain()
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: never_bare_return.k:6:18: error [SC049E]: a function returning '!' cannot return
// CHECK: never_bare_return.k:8:20: error [SC049E]: a function returning '!' cannot return
// CHECK: never_bare_return.k:12:29: error [SC049E]: a function returning '!' cannot return
// CHECK: never_bare_return.k:17:26: error [SC049E]: a function returning '!' cannot return
