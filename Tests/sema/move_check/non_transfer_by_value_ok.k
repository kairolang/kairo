// A NON_TRANSFER value made by a temporary is built where it is kept, so
// it may be returned or passed by value: a constructor call, a struct or
// enum literal, a call returning one, and an `if` whose arms are all
// temporaries. A `const` parameter borrows it. None of these is refused
// (classes-lifecycle.mdx, a temporary that initializes a variable or a
// by-value parameter is built in place; structures.mdx, a value returned
// or passed by value built in declaration order).

class Pin {
    pub var v: i32 = 0
    pub fn Pin(self) {}
    pub fn Pin(self, x: i32) { self.v = x }
    @copy fn Pin(self, const other: Self) = delete
    @move fn Pin(self, other: Self) = delete
}

struct PinS {
    var v: i32
    var p: Pin
}

enum Held {
    Some { p: Pin },
    None,
}

fn take(p: Pin) -> i32 { return p.v }

fn take_s(s: PinS) -> i32 { return s.v }

fn peek(const p: Pin) -> i32 { return p.v }

fn make(x: i32) -> Pin { return Pin(x) }

fn make_s(x: i32) -> PinS { return PinS { v: x } }

fn make_fwd(x: i32) -> Pin { return make(x) }

fn make_body(x: i32) -> Pin = Pin(x)

fn make_held() -> Held { return Held::Some { p: Pin(1) } }

fn pick(c: bool) -> Pin { return if c => Pin(2) else => Pin(3) }

fn main() -> i32 {
    var a = Pin(4)
    var r = take(Pin(1)) + take_s(PinS { v: 2 }) + take(make(3)) + take_s(make_s(4))
    r += peek(a) + make_fwd(5).v + make_body(6).v + pick(true).v
    var h = make_held()
    return r
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: error [
//
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe; test $? -eq 27
