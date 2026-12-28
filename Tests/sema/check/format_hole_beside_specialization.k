// A specialization answers for its own arguments alone: the primary's body is
// still checked at every other one.
fn <T> show(const x: T) -> string {
    return f"{x}"
}

fn <> show<[u8; 2]>(const x: [u8; 2]) -> string {
    return "two bytes"
}

fn main() -> i32 {
    const a: [u8; 2] = [65, 66]
    const b: [u8; 3] = [65, 66, 67]
    show(a)
    show(b)
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: format_hole_beside_specialization.k:15:5: error [SC081E]: a value of type '{{(const )?}}[u8; 3]' has no formatter
