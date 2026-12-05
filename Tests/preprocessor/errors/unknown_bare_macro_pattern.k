// An unknown bare `NAME!` used as a `case` pattern, plain or negated, in a
// file with no ffi import: R013E for each use and nothing else. The
// pattern parser takes the use as a literal pattern and recovers silently
// at it, as the expression parser does.

fn pick(x: i32) -> i32 {
    match x {
        case NOPE! { return 1 }
        case -NOPE! { return 2 }
        default { return 0 }
    }
}

fn main() -> i32 { return pick(1) }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: unknown_bare_macro_pattern.k:8:14: error [R013E]: unknown macro 'NOPE!' (macros must be defined or imported before use)
// CHECK-NEXT: unknown_bare_macro_pattern.k:9:15: error [R013E]: unknown macro 'NOPE!' (macros must be defined or imported before use)
