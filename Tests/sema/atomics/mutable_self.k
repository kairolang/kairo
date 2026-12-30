// A method of T is called on the value that was read: a method that may write
// through its `self` would write a copy, and is refused.

extend i64 {
    fn tripled(const self) -> i64 {
        return self * 3
    }

    fn clear(self) {
        self = 0
    }
}

fn accepted(n: *atomic i64) -> i64 {
    return (*n).tripled()
}

fn refused(n: *atomic i64) {
    (*n).clear()
}

fn bump(@inout x: i64) { }

fn unmarked() {
    var n: atomic i64 = 0
    bump(n)
}

fn main() -> i32 {
    return 0
}

// --- lit wiring ---
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not='error ['
// CHECK: mutable_self.k:19:{{[0-9]+}}: error [{{[A-Z]+[0-9]+E}}]
// CHECK: an atomic is loaded into a const value, which only a 'const self' takes
// CHECK: mutable_self.k:26:{{[0-9]+}}: error [{{[A-Z]+[0-9]+E}}]
// CHECK: an atomic cannot be passed as '@inout i64'
