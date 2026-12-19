// A constructor that sets a const field in place is cut in two before its
// body is emitted; an f-string it passes to a `const string` parameter puts
// its buffer inside the half that holds the call, and the cut still holds.

fn take(const s: string) -> usize {
    return s.size()
}

class P {
    pub const k: i32
    pub var n:   usize

    fn P(self, x: i32) {
        self.k = x
        self.n = take(f"k = {x}")
    }
}

fn main() -> i32 {
    var p = P(42)
    return if p.n == 6 && p.k == 42 => 0 else => 1
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -w -O0 -o %t.exe --cache-dir %t.d
// RUN: %t.exe
// RUN: rm -f %t.exe
// RUN: %kairo %s -w -O2 -o %t.exe --cache-dir %t.d
// RUN: %t.exe
