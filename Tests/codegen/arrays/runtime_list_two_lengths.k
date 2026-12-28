// A list converted to one run-time length and declared with another needs the
// two to be the same number. The same name is; what a pointer or an element
// holds is not known to be, however alike the two are written.

fn go(n: usize, p: *usize, v: *volatile usize, s: [usize;]) panic {
    var a: [i32; n]    = [1, 2] as [i32; n]
    var b: [i32; *p]   = [1, 2] as [i32; *p]
    var c: [i32; *v]   = [1, 2] as [i32; *v]
    var d: [i32; s[0]] = [1, 2] as [i32; s[0]]
}

fn main() -> i32 {
    return 0
}

// --- lit wiring ---
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not='error ['
// CHECK: runtime_list_two_lengths.k:7:{{[0-9]+}}: error [SC116E]: a list literal converted to one array type
// CHECK: runtime_list_two_lengths.k:8:{{[0-9]+}}: error [SC116E]
// CHECK: runtime_list_two_lengths.k:9:{{[0-9]+}}: error [SC116E]
