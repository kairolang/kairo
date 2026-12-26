// The right side of an assignment that reads the atomic it writes is two
// operations. One operator is one, and another place is another matter.

struct S { var n: atomic i64 = 0 }

struct Node { var next: atomic *Node? = null }

struct Link { var v: atomic i64 = 0 }

fn owner(v: *atomic i64, l: *Link) -> *Link {
    return l
}

fn get(p: *atomic i64) -> i64 {
    return *p
}

fn accepted(n: *atomic i64, m: *atomic i64, a: *[atomic i64; 2], i: usize) {
    *n += 1
    *n      = *m + 1
    (*a)[0] = (*a)[1] + 1
    (*a)[i] = (*a)[i + 1]
    *n      = get(n)
    (*a)[i] = get(&(*a)[i])
}

fn refused(p: *atomic i64, s: *S, x: i64) {
    var n: atomic i64 = 0
    n    = n + 1
    n    = x - n
    s->n = s->n * 2
    *p   = *p + x
    var a: [atomic i64; 2] = [0, 0]
    a[0] = a[0] - 1
}

fn popped(list: *Node) {
    var head:  atomic *Node? = list
    var *first               = unwrap!(head)
    head = first->next
    head = unwrap!(head)->next
}

fn addressed(l: *Link, a: *[atomic i64; 4]) {
    var cur: atomic *Link = l
    cur = owner(&cur->v, l)
    var n: atomic i64 = 0
    n = get(&(*a)[n])
}

fn main() -> i32 {
    return 0
}

// --- lit wiring ---
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not='error ['
// CHECK: self_update.k:29:{{[0-9]+}}: error [SC511E]: this reads 'n' and then writes it as two atomic operations; an update between them is lost
// CHECK-NEXT: fix-it:{{.*}}:"n += 1"
// CHECK-NEXT: note [{{.*}}]: for two operations on purpose, read it into a variable first
// CHECK: self_update.k:30:{{[0-9]+}}: error [SC511E]
// CHECK-NOT: fix-it
// CHECK: note [{{.*}}]: a loop around 'compare_exchange' makes it one operation; for two operations on purpose
// CHECK: self_update.k:31:{{[0-9]+}}: error [SC511E]: this reads 's->n'
// CHECK-NEXT: fix-it:{{.*}}:"s->n *= 2"
// CHECK: self_update.k:32:{{[0-9]+}}: error [SC511E]: this reads '*p'
// CHECK-NEXT: fix-it:{{.*}}:"*p += x"
// CHECK: self_update.k:34:{{[0-9]+}}: error [SC511E]: this reads 'a[0]'
// CHECK-NEXT: fix-it:{{.*}}:"a[0] -= 1"
// CHECK: self_update.k:41:{{[0-9]+}}: error [SC511E]
// CHECK-NOT: fix-it
// CHECK: self_update.k:46:{{[0-9]+}}: error [SC511E]
// CHECK: self_update.k:48:{{[0-9]+}}: error [SC511E]
