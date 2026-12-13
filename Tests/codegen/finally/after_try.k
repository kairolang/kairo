// A `finally` after a `try` / `catch` belongs to the try statement: it runs
// as soon as the try is done, on every way out of it, before the next
// statement. So the order is the try body (or the arm that caught), then the
// `finally`, then the statements after -- and a `return` out of the `try`
// runs the `finally` too.

var trace: i64 = 0
fn mark(d: i64) { trace = trace * 10 + d }

struct E { var code: i32 }

fn risky(k: i64) panic -> i64 {
    if k == 0 { panic E { code: 1 } }
    return k
}

// try (1), the finally (2), then the next statement (4).
fn ok_path() -> bool {
    trace = 0
    try { mark(risky(1)) } catch { mark(5) } finally { mark(2) }
    mark(4)
    return trace == 124
}

// The arm (5), the finally (2), then the next statement (4).
fn caught_path() {
    try { mark(risky(0)) } catch { mark(5) }
    finally { mark(2) }
    mark(4)
}

// In a block: the finally runs before 4, and 4 before 6.
fn in_block() {
    {
        try { mark(risky(3)) } catch { mark(5) } finally { mark(2) }
        mark(4)
    }
    mark(6)
}

// A `return` out of the `try` runs the `finally`.
fn returns_early() -> i64 {
    try { return risky(7) } catch { mark(5) } finally { mark(2) }
    return 0
}

fn main() -> i32 {
    if !ok_path() { return 1 }
    if trace != 124 { return 2 }
    trace = 0
    caught_path()
    if trace != 524 { return 3 }
    trace = 0
    in_block()
    if trace != 3246 { return 4 }
    trace = 0
    if returns_early() != 7 { return 5 }
    if trace != 2 { return 6 }
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
