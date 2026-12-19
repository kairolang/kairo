// A length computed from a value parameter, at an instance where it has a
// value, is the array it names.

eval fn d(n: usize) -> usize {
    return 8 / n
}

class <eval N: usize> D {
    pub var a: [i32; d(N)]
    pub fn D(self) { }
    pub fn size(const self) -> usize {
        return sizeof self.a / sizeof i32
    }
}

fn main() -> i32 {
    var x = D<4>()
    var y = D<8>()
    return if (x.size() == 2 && y.size() == 1) => 0 else => 1
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
// DIAG-NOT: error
