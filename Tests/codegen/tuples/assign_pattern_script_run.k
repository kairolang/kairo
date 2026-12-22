// A script's own statements assign to a tuple of places too: a swap, a
// call's parts and `_`.

fn pair() -> (i32, i32) { return (3, 4) }

var a: i32 = 1
var b: i32 = 2

(a, b) = (b, a)
if a != 2 || b != 1 {
    crash!("swap")
}

(a, _) = pair()
(_, b) = pair()
if a != 3 || b != 4 {
    crash!("parts")
}

// --- lit wiring -----------------------------------------------------------

// REQUIRES: clang
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
