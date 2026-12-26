// The methods of an atomic: what each refuses, and that nothing else is one.

enum Mode {
    Idle,
    Busy,
}

struct Cell {
    var n: atomic i64 = 0
}

fn make() -> Cell {
    return Cell()
}

fn refused(order: MemoryOrder, p: *const atomic i64, q: *Cell?) {
    var n: atomic i64  = 0
    var f: atomic f64  = 0.0
    var b: atomic bool = false
    var m: atomic Mode = Mode::Idle
    var e: i64         = 0
    n.store()
    n.fetch_add(1, MemoryOrder::Relaxed, 3)
    n.swap(amount: 1)
    n.compare_exchange(&e)
    n.store("text")
    n.compare_exchange(e, 1)
    n.push(1)
    f.fetch_and(1.0)
    b.fetch_add(true)
    m.fetch_max(Mode::Busy)
    n.load(MemoryOrder::Release)
    n.store(1, MemoryOrder::Acquire)
    n.compare_exchange(&e, 1, MemoryOrder::SeqCst, MemoryOrder::Release)
    n.compare_exchange(&e, 1, MemoryOrder::Relaxed, MemoryOrder::Acquire)
    n.load(order)
    n.load(3)
    p->store(1)
    make().n.store(1)
    q?->n.store(1)
    var g = n.load
    n.load(.Nope)
}

fn accepted(p: *const atomic i64) -> i64 {
    var n: atomic i64 = 0
    var e: i64        = 0
    n.store(1, MemoryOrder::Release)
    n.compare_exchange(&e, 1, MemoryOrder::AcqRel, MemoryOrder::Acquire)
    n.store(2, .Relaxed)
    n.compare_exchange(&e, 2, success: .AcqRel, failure: .Acquire)
    return p->load() + n.load(MemoryOrder::Consume)
}

// --- lit wiring ---
// RUN: { %kairo --type-check-only --cmax-errors=0 %s 2>&1 || true; } | %FileCheck %s --implicit-check-not='error ['
// CHECK: :22:5: error [SC515E]: 'store' of an atomic takes (value, order); only a memory order may be left out
// CHECK: :23:5: error [SC515E]: 'fetch_add' of an atomic takes (value, order); only a memory order may be left out
// CHECK: :24:5: error [SC515E]: 'swap' of an atomic takes (value, order); only a memory order may be left out
// CHECK: :25:5: error [SC515E]: 'compare_exchange' of an atomic takes (expected, desired, success, failure); only a memory order may be left out
// CHECK: :26:13: error [{{.*}}]:
// CHECK: :27:24: error [{{.*}}]:
// CHECK: :28:7: error [R025E]: no member named 'push' in 'atomic i64'
// CHECK: :29:5: error [SC515E]: 'fetch_and' needs an atomic of an integer or a 'bool'; this one is 'atomic f64'
// CHECK: :30:5: error [SC515E]: 'fetch_add' needs an atomic of an integer, a float or a pointer; this one is 'atomic bool'
// CHECK: :31:5: error [SC515E]: 'fetch_max' needs an atomic of an integer or a float; this one is 'atomic Mode'
// CHECK: :32:12: error [SC515E]: 'load' cannot take MemoryOrder::Release
// CHECK: :33:16: error [SC515E]: 'store' cannot take MemoryOrder::Acquire
// CHECK: :34:52: error [SC515E]: a failed exchange cannot take MemoryOrder::Release
// CHECK: :35:53: error [SC515E]: the failure order cannot be stronger than the success order
// CHECK: :36:12: error [SC515E]: the memory order must be a constant
// CHECK: :37:12: error [SC515E]: a memory order is a 'MemoryOrder', not 'i32'
// CHECK: :38:5: error [SC515E]: 'store' writes the atomic, and a 'const atomic i64' is only read
// CHECK: :39:5: error [SC515E]: 'store' needs an atomic with an address; this one is part of a temporary
// CHECK: :40:5: error [SC515E]: 'store' of an atomic is not called through '?.' or '?->'; test the pointer for null first
// CHECK: :41:13: error [SC493E]: 'load' is a method of an atomic; call it, as 'load(...)'
// CHECK: :42:12: error [SC123E]: {{.*}}'Nope'
