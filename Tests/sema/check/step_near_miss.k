// A range bound whose type has a `++` or `==` that does not fit `Step` is
// SC162E at the range, with the member that misses it. A type with neither is
// SC085E: it never meant to be stepped.

struct Counter {
    var n: i32

    fn op l++ (const self) -> Counter = Counter { n: self.n + 1 }
    fn op == (const self, const other: Counter) -> bool = self.n == other.n
}

struct Plain {
    var n: i32
}

fn main() -> i32 {
    var a = Counter { n: 1 }..Counter { n: 3 }
    var b = Plain { n: 1 }..Plain { n: 3 }
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: step_near_miss.k:17:13: error [SC162E]: 'Counter' does not conform to 'Step<Counter>': no member 'op l++' with the requirement's signature
// CHECK: note [I900N]: 'op l++' is declared here, with a signature other than the requirement's
// CHECK: step_near_miss.k:18:13: error [SC085E]: range bounds must be integers or meet 'Step', not 'Plain'
