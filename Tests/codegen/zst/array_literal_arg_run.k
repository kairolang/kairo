// An array literal of a zero-sized element passed where a parameter takes
// the array: the literal is the same array type the parameter holds, for a
// plain parameter, a generic extent and a generic element, and builds and
// destroys each element once.
import std::io

var built: i32 = 0
var freed: i32 = 0

struct Marker {}

class Guard {
    fn Guard(self) { built += 1 }
    @copy fn Guard(self, const other: Self) { built += 1 }
    fn op finally(self) { freed += 1 }
}

fn plain(const a: [Marker; 2]) -> usize {
    return a.size()
}

fn <eval N: usize> extent(const a: [Marker; N]) -> usize {
    return a.size() + N
}

fn <T, eval N: usize> both(const a: [T; N]) -> usize {
    return a.size()
}

fn <eval N: usize> held(const a: [Guard; N]) -> usize {
    return N
}

fn main() -> i32 {
    if plain([Marker {}, Marker {}]) != 2 { return 1 }
    if extent([Marker {}, Marker {}, Marker {}]) != 6 { return 2 }
    if both([Marker {}, Marker {}]) != 2 { return 3 }
    if both([7, 8, 9]) != 3 { return 4 }
    if held([Guard(), Guard()]) != 2 { return 5 }
    if built != 2 || freed != 2 { return 6 }
    io::print("ok")
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -O0 -o %t.exe
// RUN: %t.exe | %FileCheck %s
// RUN: rm -f %t.exe
// RUN: %kairo %s -O2 -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK: ok
