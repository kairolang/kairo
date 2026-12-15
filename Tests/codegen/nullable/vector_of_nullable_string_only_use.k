// The only use of `string` in the program is inside the element type of a
// vector: `string` is still defined before the vector of `string?` needs it.

fn main() -> i32 {
    var q: [string?]
    return q.size() as i32
}

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
