// Uses of another module's declarations: a bound there that names a class is
// reported there, once, and its use here adds nothing; a by-value `op ==`
// there does not make a move-only class meet `Eq` here, nor a vector of it
// comparable.
import lib::{
    Cell,
    wants,
}

fn <T impl Eq> eq(const a: T, const b: T) -> bool { return a == b }

fn main() -> i32 {
    eq(Cell("a"), Cell("a"))
    var v = [Cell("a")]
    var w = [Cell("a")]
    if v == w { return 1 }
    return wants(1) + wants<i32>(2)
}

// --- lit wiring ---
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not='error ['
// CHECK-DAG: lib.k:3:16: error [SC166E]: 'Base' is not an interface; 'impl' tests conformance to an interface
// CHECK-DAG: main.k:13:5: error [SC162E]: 'Cell' does not conform to 'Eq'
// CHECK-DAG: lib.k:8:31: note [I900N]: 'o' is taken by value here, but the requirement passes it 'const', and 'Cell' cannot be copied: write 'const o'
// CHECK-DAG: main.k:16:8: error [SC162E]: 'Cell' does not conform to 'Eq'
