// A `.V` beside a `: type` parameter is the instance's to resolve: the
// parameter has no bound to refuse its operators, each instance compares its
// own `T` with the variant, and the body is accepted as it was.

enum Dir { North, South }

fn <T: type> eq_left(t: T) -> bool { return .North == t }
fn <T: type> eq_right(t: T) -> bool { return t == .North }
fn <T: type> ne_left(t: T) -> bool { return .North != t }

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo -fduck-generics %s --type-check-only 2>&1 || true; } | %FileCheck %s --allow-empty
// CHECK-NOT: error [
