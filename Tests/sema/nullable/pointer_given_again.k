// A pointer that is given a new value is still a way to write what it points at: by a
// pointer to it, by a closure that holds it, and by the value of the assignment itself.

struct Two { pub var x: i32?; pub var k: i32 }

var kept: *Two? = null

fn wipe(pp: **Two) {
    (**pp).x = null
}

fn wipe_one(p: *Two) {
    p->x = null
}

fn late() {
    if kept? {
        unwrap!(kept)->x = null
    }
}

fn on_each_branch(c: bool) -> i32 {
    var a    = Two { x: 1, k: 0 }
    var b    = Two { x: 2, k: 0 }
    var *p   = &b
    var **pp = &p
    if c {
        p = &a
    } else {
        p = &b
    }

    if a.x? {
        wipe(pp)
        return a.x + 1
        // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC265E]: 'a.x' may be null here
    }

    return -1
}

fn twice() -> i32 {
    var a    = Two { x: 1, k: 0 }
    var b    = Two { x: 2, k: 0 }
    var *p   = &b
    var **pp = &p
    p = &a
    p = &a
    if a.x? {
        wipe(pp)
        return a.x + 1
        // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC265E]: 'a.x' may be null here
    }

    return -1
}

fn written_directly(c: bool) -> i32 {
    var a    = Two { x: 1, k: 0 }
    var b    = Two { x: 2, k: 0 }
    var *p   = &b
    var **pp = &p
    if c {
        p = &a
    } else {
        p = &b
    }

    if a.x? {
        (**pp).x = null
        return a.x + 1
        // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC265E]: 'a.x' may be null here
    }

    return -1
}

fn by_a_closure(c: bool) -> i32 {
    var a  = Two { x: 1, k: 0 }
    var b  = Two { x: 2, k: 0 }
    var *p = &b
    var go = fn ()|*p| {
        (**p).x = null
    }

    if c {
        p = &a
    } else {
        p = &b
    }

    if a.x? {
        go()
        return a.x + 1
        // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC265E]: 'a.x' may be null here
    }

    return -1
}

fn in_a_chain() -> i32 {
    var a  = Two { x: 1, k: 0 }
    var b  = Two { x: 2, k: 0 }
    var *p = &a
    var *q = &b
    q = p = &a
    if a.x? {
        wipe_one(q)
        return a.x + 1
        // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC265E]: 'a.x' may be null here
    }

    return -1
}

fn as_an_argument() -> i32 {
    var a  = Two { x: 1, k: 0 }
    var b  = Two { x: 2, k: 0 }
    var *p = &a
    if a.x? {
        wipe_one(p = &a)
        return a.x + 1
        // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC265E]: 'a.x' may be null here
    }

    return -1
}

fn kept_in_a_global() -> i32 {
    var a  = Two { x: 1, k: 0 }
    var b  = Two { x: 2, k: 0 }
    var *p = &a
    kept = (p = &a)
    if a.x? {
        late()
        return a.x + 1
        // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC265E]: 'a.x' may be null here
    }

    return -1
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not="error ["
