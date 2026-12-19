// Views of locals kept in a vector of slices that stays in their block,
// and their elements copied out into a vector of vectors.

fn total() -> i32 {
    var v:   [i32]    = [1, 2]
    var w:   [i32]    = [3]
    var all: [[i32;]] = []
    all.push(v)
    all.push(w)
    var t = 0
    for s in all {
        for x in s {
            t += x
        }
    }

    return t
}

fn copied_out() -> [[i32]] {
    var v:   [i32]    = [4, 5]
    var all: [[i32;]] = []
    all.push(v)
    var out: [[i32]] = []
    out.push(all[0].to_vec())
    return out
}

fn main() -> i32 {
    var c = copied_out()
    return total() + c[0][1]
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --allow-empty --implicit-check-not="error ["
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe; test $? -eq 11
