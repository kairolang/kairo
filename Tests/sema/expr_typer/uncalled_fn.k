// A function named where a value of its result is wanted, without the
// call's `()`: the same error in every position (the operand of `||` or
// `+`, a `requires` clause or one side of it, an `if` / `eval if`
// condition, a conversion to the result type), with a fix-it writing the
// call. A `requires` clause ends before the body's `{`, so `small<T> {`
// is never read as a brace initializer of `small<T>`.

eval fn <T> small() -> bool = true
fn ready() -> bool { return true }
fn count() -> i32 { return 3 }

fn <...T> print(...args: T) requires T impl ToString || __builtin_is_same<T, string> { }
fn <T> lone(x: T) requires small<T> { }
fn <T> paren(x: T) requires (T impl ToString || small<T>) { }

fn <T> branch(x: T) -> i32 {
    eval if __builtin_is_same<T, i32> {
        return 1
    }

    return 0
}

fn uses() -> i32 {
    if ready {
        return 1
    }

    var a = ready || false
    var b: bool = ready
    var m = 2
    var n = count + m
    var h = __builtin_is_same<i32, i32>
    var c: bool = h
    return 0
}

fn back() -> bool {
    var h = __builtin_is_same<i32, i32>
    return h
}

// The call written: nothing to report.
fn <T> called(x: T) -> i32 requires T impl ToString || __builtin_is_same<T, string>() {
    eval if __builtin_is_same<T, i32>() {
        return 1
    }

    if ready() && small<i32>() {
        return count() + 1
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not="error ["
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=FIX
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=NOTE
// DIAG-DAG: {{.*}}uncalled_fn.k:12:57: error [SC001E]: '__builtin_is_same<T, string>' is a function; did you mean to call it?
// DIAG-DAG: {{.*}}uncalled_fn.k:13:28: error [SC001E]: 'small<T>' is a function; did you mean to call it?
// DIAG-DAG: {{.*}}uncalled_fn.k:14:49: error [SC001E]: 'small<T>' is a function; did you mean to call it?
// DIAG-DAG: {{.*}}uncalled_fn.k:17:13: error [SC001E]: '__builtin_is_same<T, i32>' is a function; did you mean to call it?
// DIAG-DAG: {{.*}}uncalled_fn.k:25:8: error [SC001E]: 'ready' is a function; did you mean to call it?
// DIAG-DAG: {{.*}}uncalled_fn.k:29:13: error [SC001E]: 'ready' is a function; did you mean to call it?
// DIAG-DAG: {{.*}}uncalled_fn.k:30:19: error [SC001E]: 'ready' is a function; did you mean to call it?
// DIAG-DAG: {{.*}}uncalled_fn.k:32:13: error [SC001E]: 'count' is a function; did you mean to call it?
// DIAG-DAG: {{.*}}uncalled_fn.k:34:19: error [SC001E]: 'h' holds a function; did you mean to call it?
// DIAG-DAG: {{.*}}uncalled_fn.k:40:12: error [SC001E]: 'h' holds a function; did you mean to call it?
// FIX-COUNT-10: fix-it:{{.*}}:"()"
// NOTE-DAG: {{.*}}uncalled_fn.k:9:4: note [I900N]: 'ready' is declared here
// NOTE-DAG: {{.*}}uncalled_fn.k:10:4: note [I900N]: 'count' is declared here
// NOTE-DAG: {{.*}}uncalled_fn.k:8:13: note [I900N]: 'small' is declared here
// NOTE-DAG: {{.*}}: note [I900N]: '__builtin_is_same' is declared here
// NOTE-DAG: {{.*}}uncalled_fn.k:33:9: note [I900N]: 'h' is declared here
// NOTE-DAG: {{.*}}uncalled_fn.k:39:9: note [I900N]: 'h' is declared here
