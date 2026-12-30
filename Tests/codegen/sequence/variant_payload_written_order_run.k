// An enum's payload written in another order than its fields are declared:
// each value is bound in the order written. An array is bound by its elements, no array is copied out of a local.

import std::io::println

var ends: i32 = 0

/// The value 0 stands for nothing held, every other end is counted.
class Buf {
    pub var n: i32

    fn Buf(self, n: i32) {
        self.n = n
    }

    @move fn Buf(self, other: Self) = default

    fn op finally(self) {
        if self.n != 0 {
            ends += 1
        }
    }
}

enum Pay {
    Full { k: i32, b: Buf },
    Cells { k: i32, a: [i32; 3] },
    None
}

var steps: i32 = 0

fn step() -> i32 {
    steps += 1
    return steps
}

fn cells() -> i32 {
    var p = Pay::Cells { a: [step(), step(), step()], k: step() }
    match p {
        case .Cells(const k, const a) {
            return a[0] * 1000 + a[1] * 100 + a[2] * 10 + k
        }
        default { return 0 }
    }
}

fn main() -> i32 {
    var c = cells()
    if c != 1234 {
        println(f"cells {c}")
        return 2
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -w -o %t.exe --cache-dir %t.d
// RUN: %t.exe
