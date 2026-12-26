// An arm of an `eval if` expression is computed at compile time, so a run-time value
// in it is an error whose note names the statement form. A run-time value in the
// condition has no such note: the statement needs it at compile time too.

static count: i32 = 0

fn parameter(x: i32) -> i32 {
    return eval if sizeof usize == 8 => x else => 0
}

fn local() -> i32 {
    var y = count
    return eval if sizeof usize == 1 => 1 else => y
}

fn called() -> i32 {
    return eval if sizeof usize == 8 => local() else => 0
}

fn condition(b: bool) -> i32 {
    return eval if b => 1 else => 0
}

fn whole(x: i32) -> i32 {
    return eval x
}

fn statement(x: i32) -> i32 {
    eval if sizeof usize == 8 {
        return x
    } else {
        return 0
    }
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="statement decides"
// CHECK: eval_if_expression_runtime_arm.k:8:41: error [SC189E]: an eval context reads only compile-time values; 'x' is a run-time parameter
// CHECK: eval_if_expression_runtime_arm.k:8:{{[0-9]+}}: note [SC189N]: an arm of an 'eval if' expression is computed at compile time; an 'eval if' statement decides only its condition then
// CHECK: eval_if_expression_runtime_arm.k:13:51: error [SC189E]: an eval context reads only compile-time values; 'y' is a run-time local
// CHECK: eval_if_expression_runtime_arm.k:13:{{[0-9]+}}: note [SC189N]: an arm of an 'eval if' expression is computed at compile time; an 'eval if' statement decides only its condition then
// CHECK: eval_if_expression_runtime_arm.k:17:41: error [SC189E]: an eval context can call only 'eval' functions; 'local' is a function that is not 'eval'
// CHECK: eval_if_expression_runtime_arm.k:17:{{[0-9]+}}: note [SC189N]: an arm of an 'eval if' expression is computed at compile time; an 'eval if' statement decides only its condition then
// CHECK: eval_if_expression_runtime_arm.k:21:20: error [SC189E]
// CHECK: eval_if_expression_runtime_arm.k:25:17: error [SC189E]
