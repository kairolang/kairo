// The values a 'where' clause covers are bounded by what a constant is in its
// type: 255u8 + 1u8 is 0, so 0 to 255 have no overload.

fn side(x: i32) -> i32 where x < ((255u8 + 1u8) as i32) {
    return 1
}

fn side(x: i32) -> i32 where x >= 256 {
    return 2
}

fn main() -> i32 {
    return side(5)
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: error [SC228E]: no fallback overload for 'side' when where condition fails
