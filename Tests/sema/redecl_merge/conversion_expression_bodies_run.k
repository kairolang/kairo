// Two conversions of one class are told apart by the type each converts to,
// with an expression for a body as with a block.

class Reading {
    pub var value: i32

    fn Reading(self, value: i32) { self.value = value }

    fn op as(const self) -> i32 = self.value
    fn op as(const self) -> i64 = 100 as i64
    fn op as(const self) -> bool { return self.value != 0 }
}

fn main() -> i32 {
    var r = Reading(7)
    if r as i32 != 7 {
        return 1
    }

    if r as i64 != 100 {
        return 2
    }

    return if r as bool => 0 else => 3
}

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe
