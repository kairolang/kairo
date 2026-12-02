// A check before a `finally` holds in its body when nothing after the
// `finally` may change the place: a parameter only read through `->` and
// passed by value, a place given a value that is never null, a loop body
// whose exits leave it alone, a `finally` inside a `finally` body. A
// body's write lands at the end of its block, so code after that block
// sees it.

import std::io::println

class CI {
    pub var n: i32 = 0
    fn bump(self) { self.n += 1 }
    fn count(const self) -> i32 { return self.n }
}

fn take(c: *CI) { println(f"take {c->n}") }

// the shape of a driver entry point: the parameter is read and passed on,
// never written.
fn only_read(ci: *CI?) -> i32 {
    if ci == &null { return 0 }
    finally { ci->bump() }
    take(ci)
    ci->bump()
    if ci->count() > 3 {
        return 1
    }

    return ci->count()
}

// rewritten after the `finally`, but only with a value that is never null.
fn given_value(ci: *CI?, other: *CI) {
    if ci == &null { return }
    finally { ci->bump() }
    ci = other
}

// a loop body: every exit leaves `c` as the check left it.
fn loop_exits(ci: *CI?, n: i32) {
    var i = 0
    while i < n {
        i += 1
        var c: *CI? = ci
        if c == &null { break }
        finally { c->bump() }
        if i == 2 { continue }
        if i == 3 { break }
        take(c)
    }
}

// a `finally` inside a `finally` body, nothing after either.
fn nested(ci: *CI?) {
    if ci == &null { return }
    finally {
        finally { ci->bump() }
        ci->bump()
    }
}

// the body's write is seen after its block.
fn after_block(k: i32?) -> i32 {
    var v: i32? = k
    {
        finally { v = 1 }
    }

    return v + 1
}

// a check inside the body, whatever the rest does.
fn checked_inside(ci: *CI?) {
    finally {
        if ci != &null { ci->bump() }
    }

    ci = &null
}

fn main() {}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only --cmax-errors=0 2>&1 || true; } | %FileCheck %s --allow-empty
// CHECK-NOT: error
