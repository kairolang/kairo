// The callee of `crash!` is bound to the builtin, not looked up at the use:
// a local named `crash_with` is not called (no "not callable"), and a user
// `crash_with` that returns does not stop the path ending (no "does not
// return a value"). In an eval body `crash!` is what `todo!` is there: a
// call of the non-eval crash_with. A message `crash!` does not accept is
// reported against the builtin's parameter list.

fn crash_with(msg: string) {}

fn local_named() -> i32 {
    var crash_with = 3
    crash!("x")
}

fn user_fn_in_scope() -> i32 {
    crash!()
}

eval fn in_eval(n: i32) -> i32 {
    if n > 0 {
        return n
    }

    crash!("eval crash")
}

eval fn todo_in_eval(n: i32) -> i32 {
    if n > 0 {
        return n
    }

    todo!("eval todo")
}

fn two_args() -> i32 {
    crash!("a {}", 1)
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: crash_callee_not_captured.k:24:5: error [SC189E]: an eval context can call only 'eval' functions; 'crash_with' is a function that is not 'eval'
// CHECK-DAG: crash_callee_not_captured.k:32:5: error [SC189E]: an eval context can call only 'eval' functions; 'crash_with' is a function that is not 'eval'
// CHECK-DAG: crash_callee_not_captured.k:36:5: error [SC063E]: no matching overload for call to 'crash_with'
// CHECK-DAG: errors/crash.k:{{[0-9]+}}:{{[0-9]+}}: note [SC189N]: 'crash_with' is declared here
// CHECK-DAG: errors/crash.k:{{[0-9]+}}:{{[0-9]+}}: note [SC189N]: 'crash_with' is declared here
// CHECK-DAG: errors/crash.k:{{[0-9]+}}:{{[0-9]+}}: note [I900N]: candidate not viable: expects 1 argument(s), 2 given
