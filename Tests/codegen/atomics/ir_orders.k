// The memory order a method is given reaches the instruction; one left out, and
// every operator, is seq_cst. Each update is one instruction, with no store
// beside it.

@no_inline
fn loads(n: *atomic i64) -> i64 {
    return n->load(MemoryOrder::Relaxed) + n->load(MemoryOrder::Acquire) + n->load()
}

@no_inline
fn stores(n: *atomic i64) {
    n->store(1, MemoryOrder::Relaxed)
    n->store(2, MemoryOrder::Release)
    n->store(3)
}

@no_inline
fn updates(n: *atomic i64) {
    n->fetch_add(1, MemoryOrder::Relaxed)
    n->fetch_sub(2, MemoryOrder::Release)
    n->fetch_or(4, MemoryOrder::AcqRel)
    n->swap(5, MemoryOrder::Acquire)
    *n += 6
    *n ^= 7
    ++*n
}

@no_inline
fn exchanges(n: *atomic i64) -> bool {
    var e: i64 = 1
    var a      = n->compare_exchange(&e, 2, MemoryOrder::AcqRel)
    var b      = n->compare_exchange_weak(&e, 3, MemoryOrder::Release)
    var c = n->compare_exchange(
        &e,
        4,
        MemoryOrder::SeqCst,
        MemoryOrder::Relaxed,
    )

    return a && b && c
}

fn main() -> i32 {
    var n: atomic i64 = 0
    stores(&n)
    updates(&n)
    return if (exchanges(&n)) => 1 else => loads(&n) as i32
}

// --- lit wiring ---
// RUN: rm -rf %t.ir
// RUN: %kairo %s --emit=llvm-ir -O1 --target=x86_64-linux-gnu --cache-dir %t.ir
// RUN: %FileCheck %s < %t.ir/ir_orders.ll
// CHECK-LABEL: define {{.*}}@_ZN9ir_orders5loads
// CHECK: load atomic i64, {{.*}} monotonic
// CHECK: load atomic i64, {{.*}} acquire
// CHECK: load atomic i64, {{.*}} seq_cst
// CHECK-LABEL: define {{.*}}@_ZN9ir_orders6stores
// CHECK: store atomic i64 1, {{.*}} monotonic
// CHECK: store atomic i64 2, {{.*}} release
// CHECK: store atomic i64 3, {{.*}} seq_cst
// CHECK-LABEL: define {{.*}}@_ZN9ir_orders7updates
// CHECK-NOT: store atomic
// CHECK: atomicrmw add {{.*}} i64 1 monotonic
// CHECK: atomicrmw {{sub .* i64 2|add .* i64 -2}} release
// CHECK: atomicrmw or {{.*}} i64 4 acq_rel
// CHECK: atomicrmw xchg {{.*}} i64 5 acquire
// CHECK: atomicrmw add {{.*}} i64 6 seq_cst
// CHECK: atomicrmw xor {{.*}} i64 7 seq_cst
// CHECK: atomicrmw add {{.*}} i64 1 seq_cst
// CHECK-NOT: store atomic
// CHECK-LABEL: define {{.*}}@_ZN9ir_orders9exchanges
// CHECK: cmpxchg ptr {{.*}} acq_rel acquire
// CHECK: cmpxchg weak ptr {{.*}} release monotonic
// CHECK: cmpxchg ptr {{.*}} seq_cst monotonic
