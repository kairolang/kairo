// A shift by a local, past the width, is a run-time count even where the
// array length it makes folds: taken modulo the width, not an error.
fn main() -> i32 {
    var one: i32 = 1
    var count: i32 = 33
    var a: [u8; one << count]
    return if (a.size() == 2) => 0 else => 1
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe
