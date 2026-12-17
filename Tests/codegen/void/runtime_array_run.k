// [void; n] with a run-time n: sizeof is 0 for any n, alignof is 1, the
// declaration compiles, and the elements count and iterate.

fn size_of(n: usize) -> usize {
    return sizeof [void; n]
}

fn main() -> i32 {
    var n: usize = 5
    if sizeof [void; n] != 0 || size_of(1 << 20) != 0 || size_of(0) != 0 { return 1 }
    if alignof [void; n] != 1 { return 2 }

    var a: [void; n]
    if a.size() != 5 { return 3 }
    var seen: usize = 0
    for x in a {
        seen += 1
    }
    if seen != 5 || sizeof a != 0 { return 4 }
    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
