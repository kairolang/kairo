// A default kept past its statement, declared in another module: one lowered
// before its caller is checked, and one on an import cycle.
import self::lib::{Holder}
import self::lib::{Kept}
import self::ring_a::{ring_size}

class Der derives Kept {
    fn Der(self) { }
}

fn main() -> i32 {
    var k = Kept()
    var p = Kept("p")
    var h = Holder()
    return (k.s.size() + p.s.size() + ring_size()) as i32
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: main.k:8:8: error [SC484E]: a string view that borrows a temporary is stored by 'Kept' past the call, but the temporary is destroyed at the end of the statement
// CHECK-DAG: main.k:7:19: note [{{.*}}]: base 'Kept' is built here with no arguments, and its default 's' is a view of a temporary
// CHECK-DAG: lib.k:10:35: note [{{.*}}]: this default is a view of a temporary
// CHECK-DAG: main.k:12:13: error [SC484E]: a 'Kept' that borrows a temporary initializes 'k', but the temporary is destroyed at the end of the statement
// CHECK-DAG: lib.k:10:35: note [{{.*}}]: this default is a view of a temporary
// CHECK-DAG: main.k:14:13: error [SC484E]: a string view that borrows a temporary is stored by 'Kept' past the call, but the temporary is destroyed at the end of the statement
// CHECK-DAG: lib.k:16:9: note [{{.*}}]: field 'k' is built here with no arguments, and its default 's' is a view of a temporary
// CHECK-DAG: lib.k:10:35: note [{{.*}}]: this default is a view of a temporary
// CHECK-DAG: ring_b.k:5:13: error [SC484E]: a 'Ring' that borrows a temporary initializes 'r', but the temporary is destroyed at the end of the statement
// CHECK-DAG: ring_a.k:12:35: note [{{.*}}]: this default is a view of a temporary
