// `try X catch Y finally Z` is `{ finally Z; try X catch Y }`: Z runs on every
// way out of the try statement (normal exit, a caught panic, a return, a
// break or continue, a panic the arms rethrow) and before the statement after
// it. A `finally` that is not directly after a try is the scope-exit
// statement and keeps its timing: it runs when its block is left.

var trace: i64 = 0
fn mark(d: i64) { trace = trace * 10 + d }

struct E { var code: i32 }

fn risky(k: i64) panic -> i64 {
    if k == 0 { panic E { code: 1 } }
    return k
}

// try (1), finally (2), then the statement after the try (4).
fn normal() {
    try { mark(risky(1)) } catch { mark(5) } finally { mark(2) }
    mark(4)
}

// the same with the `finally` on the line after the closing brace
fn next_line() {
    try { mark(risky(1)) } catch { mark(5) }
    finally { mark(2) }
    mark(4)
}

// the arm that caught (5), finally (2), then 4
fn caught() {
    try { mark(risky(0)) } catch { mark(5) } finally { mark(2) }
    mark(4)
}

// several arms: the second one catches
fn several_arms() {
    try { mark(risky(0)) } catch e: E { mark(5) } catch { mark(6) } finally { mark(2) }
    mark(4)
}

// a return out of the try runs the finally; 4 is not reached
fn return_in_try() -> i64 {
    try { return risky(7) } catch { mark(5) } finally { mark(2) }
    mark(4)
    return 0
}

fn return_in_catch() -> i64 {
    try { mark(risky(0)) } catch { return 9 } finally { mark(2) }
    mark(4)
    return 0
}

// continue and break out of the try run the finally (7) on each iteration
fn in_loop() {
    for var i: i64 = 1; i < 4; ++i {
        try {
            if i == 2 { continue }
            if i == 3 { break }
            mark(risky(i))
        } catch { mark(5) } finally { mark(7) }
    }
}

// the inner finally (2) runs before the rest of the outer try body (3)
fn nested() {
    try {
        try { mark(risky(0)) } catch { mark(5) } finally { mark(2) }
        mark(3)
    } catch { mark(6) } finally { mark(1) }
    mark(4)
}

// the arm rethrows: the finally still runs, 4 is not reached
fn rethrows() panic {
    try { mark(risky(0)) } catch e: E { mark(5); panic e } finally { mark(2) }
    mark(4)
}

// a try with no finally after it is unchanged
fn plain() {
    try { mark(risky(0)) } catch { mark(5) }
    mark(4)
}

// not directly after a try: the scope-exit statement, it runs when the block
// is left (after 4), and never when a return leaves before it is reached
fn scope_exit() {
    try { mark(risky(1)) } catch { mark(5) }
    mark(4)
    finally { mark(2) }
}

fn scope_exit_first() {
    {
        finally { mark(2) }
        try { mark(risky(1)) } catch { mark(5) }
        mark(4)
    }
}

fn scope_exit_skipped() -> i64 {
    try { return risky(7) } catch { mark(5) }
    mark(4)
    finally { mark(2) }
    return 0
}

fn alone() {
    finally { mark(9) }
    mark(1)
}

fn main() -> i32 {
    trace = 0
    normal()
    if trace != 124 { return 1 }
    trace = 0
    next_line()
    if trace != 124 { return 2 }
    trace = 0
    caught()
    if trace != 524 { return 3 }
    trace = 0
    several_arms()
    if trace != 524 { return 4 }
    trace = 0
    if return_in_try() != 7 { return 5 }
    if trace != 2 { return 6 }
    trace = 0
    if return_in_catch() != 9 { return 7 }
    if trace != 2 { return 8 }
    trace = 0
    in_loop()
    if trace != 1777 { return 9 }
    trace = 0
    nested()
    if trace != 52314 { return 10 }
    trace = 0
    try { rethrows() } catch { mark(8) }
    if trace != 528 { return 11 }
    trace = 0
    plain()
    if trace != 54 { return 12 }
    trace = 0
    scope_exit()
    if trace != 142 { return 13 }
    trace = 0
    scope_exit_first()
    if trace != 142 { return 14 }
    trace = 0
    if scope_exit_skipped() != 7 { return 15 }
    if trace != 0 { return 16 }
    trace = 0
    alone()
    if trace != 19 { return 17 }
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
