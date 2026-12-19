// An eval fn that reads an array it holds at an index inside it is the
// value read, in an array length and as a generic argument.

eval fn at(i: usize) -> usize {
    var xs: [usize; 2] = [3, 4]
    xs[0] = 1
    return xs[i]
}

class <eval N: usize> Buf {
    pub fn Buf(self) { }
    pub fn len(const self) -> usize {
        return N
    }
}

fn main() -> i32 {
    var a: [i32; at(1)] = [1, 2, 3, 4]
    var b               = Buf<at(0)>()
    return if (a[3] == 4 && b.len() == 1) => 0 else => 1
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
// DIAG-NOT: error
