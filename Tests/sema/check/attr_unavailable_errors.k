// `@unavailable` takes exactly one string literal, the reason (SC144E), and
// applies only to a function, an `eval` constant, an enum variant or a field
// (SC143E). A virtual method or an override cannot be marked: a call through
// the base binds the base's declaration, so its uses would not be seen.

@unavailable
fn a0() -> i32 { return 0 }

@unavailable("x", "y")
fn a2() -> i32 { return 0 }

@unavailable(3)
fn a3() -> i32 { return 0 }

@unavailable(f"x{1}")
fn a4() -> i32 { return 0 }

@unavailable("not a function")
struct NotFn { var a: i32 = 0 }

@unavailable("not eval") var plain: i32 = 1

class B {
    virtual fn v(self) -> i32 { return 0 }
}

class D derives B {
    @unavailable("no override")
    override fn v(self) -> i32 { return 1 }
}

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="warning ["
// CHECK-DAG: attr_unavailable_errors.k:6:1: error [SC144E]: '@unavailable' takes one string literal, the reason
// CHECK-DAG: attr_unavailable_errors.k:9:{{[0-9]+}}: error [SC144E]: '@unavailable' takes one string literal, the reason
// CHECK-DAG: attr_unavailable_errors.k:12:14: error [SC144E]: '@unavailable' takes one string literal, the reason
// CHECK-DAG: attr_unavailable_errors.k:15:15: error [SC144E]: '@unavailable' takes one string literal, the reason
// CHECK-DAG: attr_unavailable_errors.k:18:1: error [SC143E]: '@unavailable' applies only to a function, an 'eval' constant, an enum variant or a field
// CHECK-DAG: attr_unavailable_errors.k:21:1: error [SC143E]: '@unavailable' applies only to a function, an 'eval' constant, an enum variant or a field
// CHECK-DAG: attr_unavailable_errors.k:28:5: error [SC143E]: '@unavailable' does not apply to a virtual method or an override: a call through the base reaches it unseen
