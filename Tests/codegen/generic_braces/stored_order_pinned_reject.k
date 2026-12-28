// A record whose fields include one that is built in place, in a generic body:
// every declaration of the record names its fields in the order written, but
// the full specialization, with nothing sized by a parameter, is stored widest
// field first. No form runs that instance's values in the order written, so the
// braces are an error, with a note that names the specialization and says it is
// the stored order that differs.

class Pin {
    pub var v: i32
    fn Pin(self, v: i32) {
        self.v = v
    }

    @copy fn Pin(self, const o: Self) = delete
    @move fn Pin(self, o: Self) = delete
}

struct <T> F {
    var p: Pin = Pin(0)
    var a: u8  = 0
    var b: u64 = 0
    var c: u8  = 0
    var t: T?  = null
}

struct <> F<bool> {
    var p: Pin  = Pin(0)
    var a: u8   = 0
    var b: u64  = 0
    var c: u8   = 0
    var t: bool = false
}

// kept as declared
struct <T> Kept {
    var p: Pin = Pin(0)
    var a: u8  = 0
    var b: u64 = 0
    var t: T?  = null
}

@layout(declared)
struct <> Kept<bool> {
    var p: Pin   = Pin(0)
    var a: u8    = 0
    var b: u64   = 0
    var t: bool? = null
}

fn step(d: i32) -> i32 {
    return d
}

fn <T> build(t: T) -> i32 {
    var f = F<T> { p: Pin(step(1)), a: step(2) as u8, b: step(3) as u64, c: step(4) as u8 }
    return f.p.v
}

fn <T> kept(t: T) -> i32 {
    var f = Kept<T> { p: Pin(step(1)), a: step(2) as u8, b: step(3) as u64 }
    return f.p.v
}

fn main() -> i32 {
    return build(5) + build(true) + kept(5) + kept(true)
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: { %kairo %s -o %t.exe 2>&1 || true; } | %FileCheck %s
// CHECK-NOT: internal compiler error
// CHECK: k:55:{{[0-9]+}}: error [SC480E]: this field cannot run in the order written
// CHECK: k:55:{{[0-9]+}}: note [SC480N]: written before it, but a specialization that serves some instances of this initializer stores it after it; write the fields in an order every declaration of the record stores them in, or mark the specialization '@layout(declared)'
// CHECK: k:26:{{[0-9]+}}: note [SC480N]: this specialization stores the fields in another order
// CHECK-NOT: error
