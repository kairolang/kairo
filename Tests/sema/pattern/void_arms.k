// A value form whose arms are all `void` has type `void`, as a statement and
// as an initializer: `x` is a `void` local.

fn f() { }
fn g() { }

fn statement(c: bool) {
    if c => f() else => g()
}

fn initializer(c: bool) {
    var x = if c => f() else => g()
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --allow-empty --implicit-check-not="error [" --implicit-check-not="warning ["
