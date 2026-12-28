// A construction whose only viable constructor has a false `requires` clause
// is refused during type checking, as a method call is, whether the instance
// is written or inferred.

class <T> Sw {
    fn Sw(self, a: T) requires typeof T != string { }
}

class <T> Two {
    fn Two(self) { }
    fn Two(self, a: T) requires typeof T != string { }
}

fn main() -> i32 {
    var a = Sw<string>("x")
    var b = Sw("x")
    var c = Two<string>("x")
    var ok = Sw<i32>(1)
    var fine = Sw(2)
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK-DAG: member_requires_ctor.k:15:{{[0-9]+}}: error [SC153E]: 'Sw' cannot be called on 'Sw<string>': its 'requires' clause does not hold
// CHECK-DAG: member_requires_ctor.k:16:{{[0-9]+}}: error [SC153E]: 'Sw' cannot be called on 'Sw<string>'
// CHECK-DAG: member_requires_ctor.k:17:{{[0-9]+}}: error [SC153E]: 'Two' cannot be called on 'Two<string>'
// CHECK-DAG: member_requires_ctor.k:6:{{[0-9]+}}: note [SC153N]: this is false for 'Sw<string>'
