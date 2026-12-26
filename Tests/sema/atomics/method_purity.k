// A method of an atomic reads or writes what another thread may write, so no
// const or pure function calls one. An eval function has its atomics to itself.

@pure fn loaded(p: *atomic i64) -> i64 {
    return p->load()
}

@pure fn swapped(p: *atomic i64) -> i64 {
    return p->swap(1)
}

eval fn counted() -> i64 {
    var n: atomic i64 = 1
    n.fetch_add(1)
    return n.load()
}

fn main() -> i32 {
    return 0
}

// --- lit wiring ---
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not='error ['
// CHECK: method_purity.k:5:12: error [SC200E]
// CHECK-SAME: call a method of an atomic, which is not a const fn
// CHECK: method_purity.k:9:12: error [SC200E]
// CHECK-SAME: call a method of an atomic, which is not a const fn
