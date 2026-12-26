// A list or a slice of u8 does not meet ToString: its text is what the bytes spell. Any other
// list has the library's `op as -> string`, so a program's own makes the cast ambiguous.

extend [i32] {
    pub fn op as (const self) -> string {
        return "own"
    }
}

fn <T impl ToString> show(const x: T) -> string {
    return x as string
}

fn main() -> i32 {
    var b: [u8] = [65]
    show(b)
    show(b[0..1])
    var v: [i32] = [1]
    var s        = v as string
    return s.size() as i32
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: container_to_string_errors.k:16:5: error [SC162E]: '[u8]' does not conform to 'ToString'
// CHECK: container_to_string_errors.k:17:5: error [SC162E]: '[const u8;]' does not conform to 'ToString'
// CHECK: container_to_string_errors.k:19:20: error [SC340E]: the conversion from '[i32]' to 'string' is ambiguous
