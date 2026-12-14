// A direct call whose argument length and the parameter's extent are both
// constants and differ never passes the entry check, so it does not
// compile. Equal constants, or a length known only at run time, compile.
@no_inline
fn len_of(x: usize) -> usize {
    return x
}

fn sum(n: usize, const a: [i32; n]) -> i32 {
    return 0
}

fn main() -> i32 {
    var v = [1, 2, 3]
    var k = len_of(3)
    return sum(3, v) + sum(4, v) + sum(k, v)
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: runtime_array_params.k:16:31: error [SC417E]: 'v' has 3 elements, but 'a' needs n = 4
// CHECK: runtime_array_params.k:9:18: note [SC417N]: 'a' is declared here, with length 'n'
// RUN: %kairo --explain SC417E | %FileCheck %s --check-prefix=EXPLAIN
// EXPLAIN: the argument's length and the parameter's differ
