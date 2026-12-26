// Every use of an atomic reads it again, so a null check says nothing of the
// next use: the value is copied to a local, and the local is checked.

struct Node { var next: atomic *Node? = null; var v: i64 = 0 }

fn accepted(n: *Node) -> i64 {
    var q = n->next
    if q != null {
        return q->v
    }

    return 0
}

fn local(n: *Node) -> i64 {
    var p: atomic *Node? = n
    if p != null {
        return p->v
    }

    return 0
}

fn field() -> i64 {
    var n = Node()
    if n.next? {
        return n.next->v
    }

    return 0
}

fn shared() {
    var p: atomic *Node? = null
    var f = fn () |*p| -> i64 {
        if *p != null {
            return (*p)->v
        }

        return 0
    }
}

fn escapes() -> *atomic i64 {
    var n: atomic i64 = 0
    return &n
}

fn main() -> i32 {
    return 0
}

// --- lit wiring ---
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not='error ['
// CHECK: no_narrowing.k:18:{{[0-9]+}}: error [SC265E]
// CHECK: an atomic is read again at every use; copy it first ('var q = p') and check that
// CHECK: no_narrowing.k:27:{{[0-9]+}}: error [SC265E]
// CHECK: copy it first ('var q = n.next') and check that
// CHECK: no_narrowing.k:37:{{[0-9]+}}: error [SC265E]
// CHECK: no_narrowing.k:46:{{[0-9]+}}: error [SC484E]
