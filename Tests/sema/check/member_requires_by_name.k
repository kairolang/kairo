// A base constructor called by name, and a base method called by name, with a
// false `requires` clause are refused during type checking on the base the
// class derives, as a construction and a `.` call are.

class <T> Base {
    fn Base(self, a: T) requires typeof T != string { }
    fn Base(self) { }
    fn get(self, a: T) -> i32 requires typeof T != string {
        return 1
    }
}

class Bad derives Base<string> {
    fn Bad(self) {
        Base<string>::Base(self, "x")
    }

    fn call(self) -> i32 {
        return Base<string>::get(self, "x")
    }
}

class Leaf derives Bad {
    fn call_up(self) -> i32 {
        return Base<string>::get(self, "x")
    }
}

class Good derives Base<i32> {
    fn Good(self) {
        Base<i32>::Base(self, 1)
    }

    fn call(self) -> i32 {
        return Base<i32>::get(self, 2)
    }
}

class <U> Through derives Base<U> {
    fn Through(self, u: U) {
        Base<U>::Base(self)
    }
}

fn main() -> i32 {
    var g = Good()
    var t = Through<string>("x")
    return g.call()
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK-DAG: member_requires_by_name.k:15:{{[0-9]+}}: error [SC153E]: 'Base' cannot be called on 'Base<string>': its 'requires' clause does not hold
// CHECK-DAG: member_requires_by_name.k:19:{{[0-9]+}}: error [SC153E]: 'get' cannot be called on 'Base<string>': its 'requires' clause does not hold
// CHECK-DAG: member_requires_by_name.k:25:{{[0-9]+}}: error [SC153E]: 'get' cannot be called on 'Base<string>'
// CHECK-DAG: member_requires_by_name.k:6:{{[0-9]+}}: note [SC153N]: this is false for 'Base<string>'
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=MET
// MET-NOT: member_requires_by_name.k:{{(31|35|41|47)}}:{{[0-9]+}}: error
