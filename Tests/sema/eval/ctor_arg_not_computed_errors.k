// An eval constructor in a generic value argument that gives no value at
// compile time is an error at the argument, with a note where it stops.
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["

fn runtime(n: i32) -> i32 { return n }

struct P {
    var x: i32
    eval fn P(self, x: i32) { self.x = x }
}

struct Even {
    var n: i32
    eval fn Even(self, n: i32) {
        eval assert n % 2 == 0, "odd"
        self.n = n
    }
}

struct Part {
    var n: i32
    eval fn Part(self, all: i32, by: i32) { self.n = all / by }
}

class Open {
    pub var shown: i32
    var secret: i32
    eval fn Open(self) { self.shown = 1  self.secret = 2 }
}

class <eval V: P> G { fn G(self) { } }
class <eval V: Even> E { fn E(self) { } }
class <eval V: Part> D { fn D(self) { } }
// CHECK-DAG: :[[#@LINE+1]]:{{[0-9]+}}: error [SC183E]: 'Open' cannot be the type of a generic value parameter: its field 'secret' is not 'pub'
class <eval V: Open> O { fn O(self) { } }

// two spellings of one parameter type, so one signature
fn same(a: G<P(1)>) -> i32 { return 1 }
// CHECK-DAG: :[[#@LINE+1]]:{{[0-9]+}}: error [R029E]: redefinition of 'same'
fn same(a: G<P { x: 1 }>) -> i32 { return 2 }

fn <eval N: i32> half() -> i32 {
    var a = E<Even(N)>()
    return 0
}

fn main() -> i32 {
    var a = E<Even(4)>()
    // CHECK-DAG: :[[#@LINE+2]]:{{[0-9]+}}: error [SC192E]: {{.*}}Even(3), which its constructor does not compute at compile time: this assertion fails
    // CHECK-DAG: :15:9: note [SC192N]: this assertion fails
    var b = E<Even(3)>()
    // CHECK-DAG: :[[#@LINE+2]]:{{[0-9]+}}: error [SC192E]: {{.*}}Part(1, 0), which its constructor does not compute at compile time: this has no value at compile time
    // CHECK-DAG: :22:{{[0-9]+}}: note [SC192N]:
    var c = D<Part(1, 0)>()
    // CHECK-DAG: :[[#@LINE+1]]:{{[0-9]+}}: error [SC192E]: {{.*}}'runtime' is not 'eval'
    var g = G<P(runtime(1))>()
    half<2>()
    // CHECK-DAG: :[[#@LINE+1]]:{{[0-9]+}}: error [SC192E]: 'V' is a value parameter of type 'Even', and this argument is Even(3), which its constructor does not compute at compile time: this assertion fails
    half<3>()
    return 0
}
