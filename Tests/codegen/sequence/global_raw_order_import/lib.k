// The imported side of main.k: a global built in place, in the order
// written, in a module of its own.

import std::io::println

pub var lseq: i32 = 0

pub fn lstep(d: i32) -> i32 {
    lseq = lseq * 10 + d
    return d
}

pub class Pin {
    pub var v: i32 = 0
    pub fn Pin(self) { }
    pub fn Pin(self, v: i32) { self.v = v }
    @copy fn Pin(self, const other: Self) = delete
    @move fn Pin(self, other: Self) = delete
    fn op finally(self) {
        println(f"drop pin {self.v}")
    }
}

// Declared v, p; written p, v below.
pub struct PinS { pub var v: i32; pub var p: Pin }

pub var made = PinS { p: Pin(lstep(1)), v: lstep(2) }

pub fn made_sum() -> i32 {
    return made.v * 10 + made.p.v
}
