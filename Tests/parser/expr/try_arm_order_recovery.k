// An arm after a default arm in a try expression reports S054E once. The
// misplaced arm is still parsed, so recovery resumes at the next arm or
// the end of the expression with no further syntax errors, whether the
// arm is typed, has a binding, or is a second default. The statement form
// has no parser rule here: arm order is checked by Sema (SC240E), so it
// cannot cascade.

struct E { var code: i32 }

fn thrower() panic(E) -> i32 { panic E { code: 1 } }

fn typed_after_bare() -> i32 {
    return try thrower() catch => 0 catch e: E => 1
}

fn binding_after_binding() -> i32 {
    return try thrower() catch e => 0 catch e2: E => 1
}

fn two_after_default() -> i32 {
    return try thrower() catch => 0 catch e: E => 1 catch => 2
}

fn newline_arms() -> i32 {
    return try thrower()
        catch => 0
        catch e: E => 1
}

fn after() -> i32 {
    return try thrower() catch => 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="warning ["
// CHECK: try_arm_order_recovery.k:13:37: error [S054E]: no catch arm may follow a default 'catch' (the default is terminal)
// CHECK: try_arm_order_recovery.k:17:39: error [S054E]: no catch arm may follow a default 'catch' (the default is terminal)
// CHECK: try_arm_order_recovery.k:21:37: error [S054E]: no catch arm may follow a default 'catch' (the default is terminal)
// CHECK: try_arm_order_recovery.k:21:53: error [S054E]: no catch arm may follow a default 'catch' (the default is terminal)
// CHECK: try_arm_order_recovery.k:27:9: error [S054E]: no catch arm may follow a default 'catch' (the default is terminal)
