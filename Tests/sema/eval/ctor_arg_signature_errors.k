// What an eval constructor in a generic value argument is held to before it is
// run: its own arguments are computed at compile time, and the type it gives is
// the one its braces give, so two such signatures are one.
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["

fn runtime(n: i32) -> i32 {
    return n
}

struct P {
    var x: i32
    eval fn P(self, x: i32) {
        self.x = x
    }
}

class <eval V: P> G {
    fn G(self) { }
}

fn same(a: G<P(1)>) -> i32 {
    return 1
}

// CHECK-DAG: :[[#@LINE+1]]:{{[0-9]+}}: error [R029E]: redefinition of 'same'
fn same(a: G<P { x: 1 }>) -> i32 {
    return 2
}

fn main() -> i32 {
    // CHECK-DAG: :[[#@LINE+1]]:{{[0-9]+}}: error [SC192E]: {{.*}}'runtime' is not 'eval'
    var g = G<P(runtime(1))>()
    return 0
}
