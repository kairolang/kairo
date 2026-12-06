// `&a` / `&v` for an `@inout x: [T;]` parameter needs a mutable array or
// vector of the slice's element: a const one, a temporary and another
// element type stay errors, while a mutable array and vector bind.

fn fill(@inout buf: [u8;]) -> usize {
    buf[0] = 7
    return buf.size()
}

fn mkv() -> [u8] {
    return [1, 2]
}

fn main() {
    const ca:    [u8; 4]  = [0, 1, 2, 3]
    const cv:    [u8]     = [1]
    var   wrong: [i32; 2] = [1, 2]
    var   a:     [u8; 2]  = [1, 2]
    var   v:     [u8]     = [3]
    var   p               = fill(&ca)
    var   q               = fill(&cv)
    var   r               = fill(&mkv())
    var   s               = fill(&wrong)
    var   t               = fill(&a) + fill(&v)
}

// --- lit wiring ---
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s
// CHECK: inout_view_arg_reject.k:20:29: error [SC063E]: no matching overload for call to 'fill'
// CHECK: note [I900N]: candidate not viable: parameter 'buf' is '@inout' and needs a mutable lvalue of type '[u8;]'; got 'const [u8; 4]'
// CHECK: inout_view_arg_reject.k:21:29: error [SC063E]: no matching overload for call to 'fill'
// CHECK: note [I900N]: candidate not viable: parameter 'buf' is '@inout' and needs a mutable lvalue of type '[u8;]'; got 'const [u8]'
// CHECK: inout_view_arg_reject.k:22:34: error [SC069E]: cannot take the address of a temporary
// CHECK: inout_view_arg_reject.k:23:29: error [SC063E]: no matching overload for call to 'fill'
// CHECK: note [I900N]: candidate not viable: parameter 'buf' is '@inout' and needs a mutable lvalue of type '[u8;]'; got '[i32; 2]'
// CHECK-NOT: error
