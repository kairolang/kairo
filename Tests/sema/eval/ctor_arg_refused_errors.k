// A body of an eval constructor whose value is not computed here as at run
// time is an error at the argument, never another value.
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["

class Base {
    pub var v: i32 = 0
    pub eval fn Base(self) { }
    pub virtual eval fn kind(const self) -> i32 {
        return 1
    }

    pub eval fn fill(self) {
        self.v = self.kind()
    }
}

class Over derives Base {
    pub var w: i32 = 0
    pub override eval fn kind(const self) -> i32 {
        return 2
    }

    pub eval fn Over(self) {
        Base::Base(self)
        self.fill()
    }
}

struct Wide {
    var v: i32
    fn Wide(self, a: i32) {
        self.v = a
    }

    eval fn Wide(self, a: i64) {
        self.v = 7
    }
}

struct Picks {
    var v: i32
    eval fn Picks(self, n: i32) {
        // CHECK-DAG: :[[#@LINE+1]]:{{[0-9]+}}: error [SC189E]: an eval context can call only 'eval' functions; 'Wide' is a constructor that is not 'eval'
        var w = Wide(n)
        self.v = w.v
    }
}

struct Div {
    var x: i32
    eval fn Div(self, x: i32) {
        var y = 10 / x
        self.x = 1
    }
}

struct Big {
    var v: bool
    eval fn Big(self, a: u128, b: u128) {
        self.v = a - b > 0
    }
}

class <eval V: Over> O {
    fn O(self) { }
}

class <eval V: Picks> P {
    fn P(self) { }
}

class <eval V: Div> D {
    fn D(self) { }
}

class <eval V: Big> B {
    fn B(self) { }
}

class <eval N: i32> I {
    fn I(self) { }
}

fn <eval N: i32> unused() -> i32 {
    var a = D<Div(N)>()
    return 0
}

fn main() -> i32 {
    // CHECK-DAG: :[[#@LINE+1]]:{{[0-9]+}}: error [SC192E]: {{.*}}'Over' has a 'kind' of its own
    var a = O<Over()>()
    // CHECK-DAG: :[[#@LINE+1]]:{{[0-9]+}}: error [SC192E]: {{.*}}the constructor of 'Wide' this calls is not 'eval'
    var b = P<Picks(1)>()
    // CHECK-DAG: :[[#@LINE+1]]:{{[0-9]+}}: error [SC192E]: {{.*}}Div(0), which its constructor does not compute at compile time
    var d = D<Div(0)>()
    // CHECK-DAG: :[[#@LINE+1]]:{{[0-9]+}}: error [SC192E]: {{.*}}Big(1, 2), which its constructor does not compute at compile time
    var e = B<Big(1, 2)>()
    // the member of an object that has no value
    // CHECK-DAG: :[[#@LINE+1]]:{{[0-9]+}}: error [SC192E]:
    var f = I<Div(0).x>()
    unused<2>()
    // CHECK-DAG: :[[#@LINE+1]]:{{[0-9]+}}: error [SC192E]: {{.*}}Div(0), which its constructor does not compute at compile time
    return unused<0>()
}
