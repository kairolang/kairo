// A bool `op ==` and an Ordering `op <=>` derive the other comparisons as
// before: `!=` from `==`, `<` `<=` `>` `>=` from `<=>`, and `==` / `!=`
// from `<=>` on a type with no `op ==`.

struct B {
    var v: i32
    fn op == (self, o: B) -> bool { return self.v == o.v }
}

struct O {
    var v: i32
    fn op <=> (self, o: O) -> Ordering {
        if self.v < o.v { return Ordering::Less }
        if self.v > o.v { return Ordering::Greater }
        return Ordering::Equal
    }
}

fn main() -> i32 {
    var a = B { v: 1 }
    var b = B { v: 2 }
    var x = O { v: 1 }
    var y = O { v: 2 }
    if !(a != b) { return 1 }
    if !(x < y) || !(x <= y) || x > y || x >= y { return 2 }
    if x == y || !(x != y) { return 3 }
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: error [
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
