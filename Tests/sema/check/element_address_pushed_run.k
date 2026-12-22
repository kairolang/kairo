// Element addresses in a container are accepted while the vector they point
// into lives as long: the caller's own, or one read in the same block.

fn lent(const v: [i32]) -> [*const i32] {
    var out: [*const i32] = []
    out.push(const &v[0])
    out.push(const &v[1])
    return out
}

fn read_here() -> i32 {
    var v:   [i32]        = [3, 4]
    var out: [*const i32] = []
    out.push(const &v[1])
    return *out[0]
}

fn main() -> i32 {
    var w: [i32] = [1, 2]
    var p        = lent(w)
    return *p[0] + *p[1] + read_here()
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --allow-empty --implicit-check-not="error ["
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe; test $? -eq 7
