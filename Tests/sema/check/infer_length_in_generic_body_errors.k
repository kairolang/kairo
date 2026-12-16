// Two arrays whose lengths are different parameters of the enclosing body do
// not give one length, and a length does not name another one.
fn <eval M: usize> same(const a: [i32; M], const b: [i32; M]) -> usize {
    return M
}

fn <eval M: usize> length(const a: [i32; M]) -> usize {
    return M
}

fn <eval A: usize, eval B: usize> f() -> usize {
    var a: [i32; A]
    var b: [i32; B]
    var c = same(a, a) + length(b)
    return c + same(a, b)
}

fn main() -> i32 {
    return f<2, 2>() as i32
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: infer_length_in_generic_body_errors.k:15:16: error [SC063E]: no matching overload for call to 'same'
