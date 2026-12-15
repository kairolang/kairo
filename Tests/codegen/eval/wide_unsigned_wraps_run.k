// Arithmetic of an unsigned type past 64 bits that goes below zero is 2^N less,
// not negative: a constant computed over it is the value of the run time.
class <eval N: i32> At {
    fn At(self) { }
    fn get(const self) -> i32 {
        return N
    }
}

eval A:    u128 = 1
eval B:    u128 = 2
eval HIGH: i32  = ((A - B) >> 100) as i32

fn main() -> i32 {
    var high = At<HIGH>().get()
    return if (high == 268435455) => 0 else => 1
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
