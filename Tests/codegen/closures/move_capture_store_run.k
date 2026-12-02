// A closure with a MOVE capture is stored without a copy: written where it
// is stored, or handed off with `std::move`, into a field, a vector and a
// constructor's parameter that moves it on; a local holding one is
// returned (a move). Each capture is destroyed once, with the closure. A
// closure whose captures are all COPY is stored by copy. A copy of a
// closure with a MOVE capture is refused
// (sema/move_check/closure_move_capture_copy.k).

import std
import std::io::println

var live: i32 = 0

class Handle {
    pub var id: i32 = 0
    fn Handle(self, id: i32) { self.id = id; live += 1 }
    @move fn Handle(self, other: Self) { self.id = other.id; other.id = 0 }
    fn op finally(self) { if self.id != 0 { live -= 1 } }
}

class Mover {
    pub var f: fn() -> i32
    fn Mover(self, f: fn() -> i32) { self.f = std::move(f) }
}

struct Slot { pub var f: fn() -> i32 }

fn field_moved() -> i32 {
    var h = Handle(1)
    var f = fn () -> i32 { return h.id }
    var s = Slot { f: fn () -> i32 { return 0 } }
    s.f = std::move(f)
    return s.f()
}

fn field_written() -> i32 {
    var h = Handle(2)
    var s = Slot { f: fn () -> i32 { return 0 } }
    s.f = fn () -> i32 { return h.id }
    return s.f()
}

fn pushed() -> i32 {
    var h = Handle(3)
    var f = fn () -> i32 { return h.id }
    var v: [fn() -> i32] = []
    v.push(std::move(f))
    return v[0]()
}

fn param_moved() -> i32 {
    var h = Handle(4)
    var k = Mover(fn () -> i32 { return h.id })
    return k.f()
}

fn returned() -> fn() -> i32 {
    var h = Handle(6)
    var f = fn () -> i32 { return h.id }
    return f
}

fn call_returned() -> i32 {
    var r = returned()
    return r()
}

fn copy_captures() -> i32 {
    var n = 5
    var f = fn () -> i32 { return n }
    var s = Slot { f: f }
    var v: [fn() -> i32] = []
    v.push(f)
    var g = f
    return s.f() + v[0]() + g() + f()
}

fn main() -> i32 {
    println(f"field moved: {field_moved()} live={live}")
    println(f"field written: {field_written()} live={live}")
    println(f"pushed: {pushed()} live={live}")
    println(f"param moved: {param_moved()} live={live}")
    println(f"returned: {call_returned()} live={live}")
    println(f"copy captures: {copy_captures()}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --check-prefix=OUT --match-full-lines
// OUT:      field moved: 1 live=0
// OUT-NEXT: field written: 2 live=0
// OUT-NEXT: pushed: 3 live=0
// OUT-NEXT: param moved: 4 live=0
// OUT-NEXT: returned: 6 live=0
// OUT-NEXT: copy captures: 20
