// Where a runtime array may not appear: a by-value parameter takes no
// array (SC045E), and `typeof a` names the type without the length, so it
// declares nothing (SC410E, the length written out in the message). A type
// alias is in runtime_array_alias.k: its error stops Sema before typing.
@no_inline
fn len_of(x: usize) -> usize {
    return x
}

fn by_value(n: usize, a: [i32; n]) { }

fn other() { }

fn main() -> i32 {
    var n = len_of(3)
    var a: [i64; n]
    var t: typeof a
    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: runtime_array_positions.k:10:23: error [SC045E]: parameter 'a' takes an array by value; write 'const', '@inout', or take a slice
// CHECK-DAG: runtime_array_positions.k:17:12: error [SC410E]: a runtime array's length is not part of its type; write '[i64; a.size()]'
