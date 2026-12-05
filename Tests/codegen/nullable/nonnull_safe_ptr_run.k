// A program built with -fnonnull-safe-pointers runs the same at -O0 and -O2:
// `*T` parameters, returns and field reads keep their values, and a null
// `*T?` or `unsafe *T` is still seen as null. At -O0 a null that reaches a
// `*T` parameter through an unsafe cast traps where the parameter is read.

class Node {
    pub var v:        i32
    pub var next:     *Node?
    pub var self_ref: *i32

    fn Node(self, v: i32, at: *i32) {
        self.v        = v
        self.next     = &null
        self.self_ref = at
    }

    fn target(self) -> *i32 {
        return self.self_ref
    }
}

@no_inline
fn deref(p: *i32) -> i32 {
    if p == &null {
        return -100
    }

    return *p
}

@no_inline
fn link_or(n: *Node, d: i32) -> i32 {
    var *c? = n->next
    if c? {
        return c->v
    }

    return d
}

@no_inline
fn raw_or(p: unsafe *i32, d: i32) -> i32 {
    if p == &null {
        return d
    }

    return unsafe (*p)
}

@no_inline
fn pick(a: *i32, b: *i32, first: bool) -> *i32 {
    if first {
        return a
    }

    return b
}

fn main(argc: i32) -> i32 {
    var x = 7
    var y = 9
    var n = Node(1, &x)
    var m = Node(2, &y)
    n.next = &m
    var *t = n.target()
    if deref(t) != 7 {
        return 1
    }

    if link_or(&n, -1) != 2 || link_or(&m, -1) != -1 {
        return 2
    }

    var raw: unsafe *i32 = &null
    if raw_or(raw, 5) != 5 || raw_or(unsafe &y, 5) != 9 {
        return 3
    }

    if *pick(&x, &y, true) != 7 || *pick(&x, &y, false) != 9 {
        return 4
    }

    // Any argument at all: the unsafe null reaches a `*T` parameter.
    if argc > 1 {
        return deref(unsafe (raw as *i32))
    }

    return 0
}

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -rf %t.d %t.exe %t.opt.exe
// RUN: %kairo %s -O0 -fnonnull-safe-pointers -o %t.exe --cache-dir %t.d/o0
// RUN: %t.exe
// RUN: not --crash %t.exe null
// RUN: %kairo %s -O2 -fnonnull-safe-pointers -o %t.opt.exe --cache-dir %t.d/o2
// RUN: %t.opt.exe
