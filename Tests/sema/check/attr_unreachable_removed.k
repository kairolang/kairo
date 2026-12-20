// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s
//
// `@unreachable` is not an attribute: on a branch or on a declaration it is
// an unknown name. `@unavailable("reason")` is the one declaration marker and
// still reports every use.

fn branch(x: i32) -> i32 {
    // CHECK-DAG: attr_unreachable_removed.k:[[@LINE+1]]:5: error [SC145E]: unknown attribute '@unreachable'
    @unreachable if x == 0 { return 0 }
    return 1
}

// CHECK-DAG: attr_unreachable_removed.k:[[@LINE+1]]:1: error [SC145E]: unknown attribute '@unreachable'
@unreachable("never")
fn dup(fd: i32) -> i32 { return fd }

@unavailable("no gone here")
fn gone(fd: i32) -> i32 { return fd }

fn use_gone() -> i32 {
    // CHECK-DAG: attr_unreachable_removed.k:[[@LINE+1]]:12: error [SC396E]: {{.*}}no gone here
    return gone(1)
}
