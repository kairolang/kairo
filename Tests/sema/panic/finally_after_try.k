// A `finally` written right after a `try` / `catch`, on the try's closing
// line (`} finally {`) or the next, is part of the try statement: it runs on
// every way out of it. Nothing about it is diagnosed. A `finally` anywhere
// else is the scope-exit statement and is not diagnosed either.

struct E { var code: i32 }

fn risky(k: i32) panic -> i32 {
    if k == 0 { panic E { code: 1 } }
    return k
}

fn note(x: i32) {}

fn same_line() {
    try { note(risky(1)) } catch { note(5) } finally { note(2) }
    note(3)
}

fn next_line(k: i32) -> i32 {
    try {
        note(risky(k))
    } catch e: E {
        note(e.code)
    }
    finally { note(2) }
    return 0
}

fn nested(k: i32) {
    if k > 0 {
        try { note(risky(k)) } catch { note(5) }
        finally { note(2) }
    }
}

fn in_closure() {
    var f = fn () { try { note(risky(1)) } catch { note(5) } finally { note(2) } }
    f()
}

// Not warned: a standalone `finally`, one first in its block, one with a
// statement between it and the `try`.
fn standalone() {
    finally { note(1) }
    note(2)
}

fn first_in_block(k: i32) {
    { finally { note(2) } try { note(risky(k)) } catch { note(5) } }
}

fn separated(k: i32) {
    try { note(risky(k)) } catch { note(5) }
    note(4)
    finally { note(2) }
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --allow-empty --implicit-check-not="error [" --implicit-check-not="warning ["
