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
// CHECK: :22:5: error [SC021E]: missing argument for parameter 'value'
// CHECK: :23:5: error [SC063E]: no matching overload for call to 'fetch_add'
// CHECK: :24:5: error [SC019E]: no parameter named 'amount'
// CHECK: :25:5: error [SC063E]: no matching overload for call to 'compare_exchange'
// CHECK: :26:5: error [SC063E]: no matching overload for call to 'store'
// CHECK: :27:24: error [SC097E]: argument to '@inout' parameter 'expected' must be marked with '&'
// CHECK: :28:7: error [R025E]: no member named 'push' in 'atomic i64'
// CHECK: :29:5: error [SC153E]: 'fetch_and' cannot be called on 'atomic f64': its 'requires' clause does not hold
// CHECK: :30:5: error [SC153E]: 'fetch_add' cannot be called on 'atomic bool': its 'requires' clause does not hold
// CHECK: :31:5: error [SC153E]: 'fetch_max' cannot be called on 'atomic Mode': its 'requires' clause does not hold
// CHECK: :32:12: error [SC515E]: 'load' cannot take MemoryOrder::Release
// CHECK: :33:16: error [SC515E]: 'store' cannot take MemoryOrder::Acquire
// CHECK: :34:52: error [SC515E]: a failed exchange cannot take MemoryOrder::Release
// CHECK: :35:53: error [SC515E]: the failure order cannot be stronger than the success order
// CHECK: :36:12: error [SC515E]: the memory order must be a constant
// CHECK: :37:5: error [SC063E]: no matching overload for call to 'load'
// CHECK: :38:5: error [SC063E]: no matching overload for call to 'store'
// CHECK: 'store' is not const; it cannot be called on a const object
// CHECK: :39:5: error [SC515E]: 'store' needs an atomic with an address; this one is part of a temporary
// CHECK: :40:5: error [SC515E]: 'store' of an atomic is not called through '?.' or '?->'; test the pointer for null first
// CHECK: :41:13: error [SC094E]: 'n.load' is a function, not a value here; call it
// CHECK: :42:5: error [SC063E]: no matching overload for call to 'load'
