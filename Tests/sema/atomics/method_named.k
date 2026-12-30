// The library declares the methods of an atomic, so a call of one binds by
// name, fills in what is left out and converts as any call does; and one that
// is not called, or that the compiler does not do, is an error here and no
// missing symbol later.

type Node = i64

fn accepted(n: *atomic i64, p: *atomic *Node, small: i32) -> bool {
    var e: i64 = 0
    n->store(order: .Release, value: 1)
    n->store(small)
    n->fetch_add(order: .Relaxed, value: 2)
    p->fetch_add(1)
    p->fetch_sub(small as isize)
    return n->compare_exchange_weak(desired: 3, failure: .Relaxed, expected: &e)
}

fn refused(n: *atomic i64, p: *atomic *Node, v: *atomic unsafe *void, count: u64) {
    n->store(valu: 1)
    n->store(value: 1, value: 2)
    n->store(value: 1, order: .Relaxed, success: .Relaxed)
    n->store(0.5)
    p->fetch_add(count)
    p->fetch_and(1)
    v->fetch_add(1)
    n->load<i64>()
    var f = n->load
    var g = &n->load
    n->load.size()
    n->store
}

fn main() -> i32 {
    return 0
}

// --- lit wiring ---
// RUN: { %kairo --type-check-only --cmax-errors=0 %s 2>&1 || true; } | %FileCheck %s --implicit-check-not='error ['
// CHECK: :19:5: error [SC019E]: no parameter named 'valu'
// CHECK: :20:5: error [SC020E]: parameter 'value' was already given
// CHECK: :21:5: error [SC019E]: no parameter named 'success'
// CHECK: :22:5: error [SC063E]: no matching overload for call to 'store'
// CHECK: :23:5: error [SC063E]: no matching overload for call to 'fetch_add'
// CHECK: cannot convert argument of type 'u64' to parameter 'value' of type 'isize'
// CHECK: :24:5: error [{{SC063E|SC153E}}]: {{.*}}'fetch_and'
// CHECK: :25:5: error [SC515E]: 'fetch_add' moves a pointer by elements, and an 'atomic {{.*}}void' has none of a known size
// CHECK: :26:5: error [SC063E]: no matching overload for call to 'load'
// CHECK: :27:13: error [SC094E]: 'n->load' is a function, not a value here; call it
// CHECK: :28:14: error [SC094E]: 'n->load' is a function, not a value here; call it
// CHECK: :29:5: error [SC100E]: cannot access a member of a function; call it first
// CHECK: :30:5: error [SC094E]: 'n->store' is a function, not a value here; call it
