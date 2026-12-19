// A range bound type that is neither an integer nor meets Step is SC085E,
// and the message names Step. An 'eval for' over a Step range steps it at
// compile time, so its '++' and '==' must be eval fns: SC194E names the one.

struct Point {
    var x: i32
}

extend Point {
    pub fn op == (const self, const o: Point) -> bool {
        return self.x == o.x
    }
}

fn main() -> i32 {
    var a = 0
    for f in 0.5..3.5 {
        a += 1
    }

    var r = Point { x: 1 }..Point { x: 3 }
    eval for t in T1..T3 {
        a += 1
    }

    eval for t in K1..K3 {
        a += 1
    }

    return a
}

// '++' is not an eval fn
struct Tick {
    var n: i32
}

extend Tick {
    pub fn op l++ (self) -> Tick {
        self.n += 1
        return self
    }

    pub eval fn op == (const self, const o: Tick) -> bool {
        return self.n == o.n
    }
}

eval T1 = Tick { n: 1 }
eval T3 = Tick { n: 3 }

// '==' is not an eval fn
struct Tock {
    var n: i32
}

extend Tock {
    pub eval fn op l++ (self) -> Tock {
        self.n += 1
        return self
    }

    pub fn op == (const self, const o: Tock) -> bool {
        return self.n == o.n
    }
}

eval K1 = Tock { n: 1 }
eval K3 = Tock { n: 3 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK-DAG: step_range_err.k:17:14: error [SC085E]: range bounds must be integers or meet 'Step', not 'f64'
// CHECK-DAG: step_range_err.k:21:13: error [SC085E]: range bounds must be integers or meet 'Step', not 'Point'
// CHECK-DAG: step_range_err.k:22:19: error [SC194E]: an 'eval for' steps its range of 'Tick' at compile time, so its '++' must be an 'eval fn';
// CHECK-DAG: step_range_err.k:26:19: error [SC194E]: an 'eval for' steps its range of 'Tock' at compile time, so its '==' must be an 'eval fn';
