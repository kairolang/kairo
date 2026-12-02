// A `finally` body runs at every exit of its block, after any part of the
// rest of the block ran. A place checked before the `finally` stays checked
// in the body only if nothing after the `finally` may change it; otherwise
// the read in the body is an error with two notes: where the place may
// change, and the exit the body runs at. A write in a body does not reach
// the statements after the `finally`; it lands where the body runs, at the
// end of the block and on a `break` out of it.

class CI { fn bump(self) {} }

// set to null after the `finally`: the body runs at the end of the block.
fn later_null(ci: *CI?) {
    if ci == &null { return }
    finally { ci->bump() }
    ci = &null
}

// the change is on the path that ends at the block's end, not on the one
// that returns.
fn other_path_returns(ci: *CI?, c: bool) {
    if ci == &null { return }
    finally { ci->bump() }
    if c {
        ci = &null
    } else {
        return
    }
}

// the change is followed by a `return`: the body runs there.
fn returns_after(ci: *CI?, c: bool) -> i32 {
    if ci == &null { return 0 }
    finally { ci->bump() }
    if c {
        ci = &null
        return 1
    }

    return 2
}

// a write in the body does not reach the read after the `finally`.
fn body_write(k: i32?) -> i32 {
    var v: i32? = k
    finally { v = 1 }
    return v + 1
}

// a `break` out of the loop body runs the body.
fn loop_break(ci: *CI?, n: i32) {
    var i = 0
    while i < n {
        i += 1
        var c: *CI? = ci
        if c == &null { break }
        finally { c->bump() }
        if i == 2 {
            c = &null
            break
        }
    }
}

// so does a `continue`.
fn loop_continue(ci: *CI?, n: i32) {
    var i = 0
    while i < n {
        i += 1
        var c: *CI? = ci
        if c == &null { continue }
        finally { c->bump() }
        if i == 2 {
            c = &null
            continue
        }
    }
}

// a `finally` inside a `finally` body runs when that body ends.
fn nested(ci: *CI?) {
    if ci == &null { return }
    finally {
        finally { ci->bump() }
        ci = &null
    }
}

// a `finally` written later runs first.
fn written_later(ci: *CI?) {
    if ci == &null { return }
    finally { ci->bump() }
    finally { ci = &null }
}

// the body's write lands at the end of its block, after the rest of it.
fn lands_at_block_end(k: i32) -> i32 {
    var v: i32? = k
    {
        finally { v = null }
        v = 5
    }

    return v + 1
}

// and on a `break` out of the loop.
fn lands_at_break(k: i32) -> i32 {
    var v: i32? = k
    loop {
        finally { v = null }
        v = 5
        break
    }

    return v + 1
}

// a loop body's `finally` runs after the body's later writes, so the next
// pass starts from what the body left.
fn loop_head(k: i32, n: i32) -> i32 {
    var v: i32? = k
    var s = 0
    var i = 0
    while i < n {
        i += 1
        s += v
        finally { v = null }
        v = 5
    }

    return s
}

fn main() {}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only --cmax-errors=0 2>&1 || true; } | %FileCheck %s
// CHECK: finally_rest_changes.k:14:15: error [SC265E]: 'ci' may be null here; check it with 'if ci?' first
// CHECK-NEXT: finally_rest_changes.k:15:5: note [I900N]: 'ci' may be changed here, after the 'finally' and before its body runs
// CHECK-NEXT: finally_rest_changes.k:16:1: note [I900N]: the 'finally' body runs here, when its block is left
// CHECK: finally_rest_changes.k:22:15: error [SC265E]: 'ci' may be null here; check it with 'if ci?' first
// CHECK-NEXT: finally_rest_changes.k:24:9: note [I900N]: 'ci' may be changed here, after the 'finally' and before its body runs
// CHECK-NEXT: finally_rest_changes.k:28:1: note [I900N]: the 'finally' body runs here, when its block is left
// CHECK: finally_rest_changes.k:33:15: error [SC265E]: 'ci' may be null here; check it with 'if ci?' first
// CHECK-NEXT: finally_rest_changes.k:35:9: note [I900N]: 'ci' may be changed here, after the 'finally' and before its body runs
// CHECK-NEXT: finally_rest_changes.k:36:9: note [I900N]: the 'finally' body runs here, when its block is left
// CHECK: finally_rest_changes.k:46:12: error [SC265E]: 'v' may be null here; check it with 'if v?' first
// CHECK-NEXT: finally_rest_changes.k:44:5: note [I900N]: 'v' is given a value that may be null here
// CHECK-NEXT: finally_rest_changes.k:45:15: note [I900N]: this sets 'v' in a 'finally' body, which runs only when its block is left; it does not reach this read
// CHECK: finally_rest_changes.k:56:19: error [SC265E]: 'c' may be null here; check it with 'if c?' first
// CHECK-NEXT: finally_rest_changes.k:58:13: note [I900N]: 'c' may be changed here, after the 'finally' and before its body runs
// CHECK-NEXT: finally_rest_changes.k:59:13: note [I900N]: the 'finally' body runs here, when its block is left
// CHECK: finally_rest_changes.k:71:19: error [SC265E]: 'c' may be null here; check it with 'if c?' first
// CHECK-NEXT: finally_rest_changes.k:73:13: note [I900N]: 'c' may be changed here, after the 'finally' and before its body runs
// CHECK-NEXT: finally_rest_changes.k:74:13: note [I900N]: the 'finally' body runs here, when its block is left
// CHECK: finally_rest_changes.k:83:19: error [SC265E]: 'ci' may be null here; check it with 'if ci?' first
// CHECK-NEXT: finally_rest_changes.k:84:9: note [I900N]: 'ci' may be changed here, after the 'finally' and before its body runs
// CHECK-NEXT: finally_rest_changes.k:85:5: note [I900N]: the 'finally' body runs here, when its block is left
// CHECK: finally_rest_changes.k:91:15: error [SC265E]: 'ci' may be null here; check it with 'if ci?' first
// CHECK-NEXT: finally_rest_changes.k:92:15: note [I900N]: 'ci' may be changed here, after the 'finally' and before its body runs
// CHECK-NEXT: finally_rest_changes.k:93:1: note [I900N]: the 'finally' body runs here, when its block is left
// CHECK: finally_rest_changes.k:103:12: error [SC265E]: 'v' is always null here
// CHECK-NEXT: finally_rest_changes.k:99:19: note [I900N]: 'v' is set to null here
// CHECK: finally_rest_changes.k:115:12: error [SC265E]: 'v' is always null here
// CHECK-NEXT: finally_rest_changes.k:110:19: note [I900N]: 'v' is set to null here
// CHECK: finally_rest_changes.k:126:14: error [SC265E]: 'v' may be null here; check it with 'if v?' first
// CHECK-NEXT: finally_rest_changes.k:127:19: note [I900N]: 'v' may be changed in the loop here, so it may be null at the top of the loop
// CHECK-NOT: error
