// A generic local with no default that a whole assignment builds runs, with
// the argument written or inferred; one that nothing assigns is never built.

fn <T> never_set(y: T) -> i32 {
    var t: T
    return 1
}

fn <T> set_then_read(y: T) -> T {
    var t: T
    t = y
    return t
}

fn <T> either(y: T, z: T, c: bool) -> T {
    var t: T
    if c {
        t = y
    } else {
        t = z
    }

    return t
}

fn main() -> i32 {
    // 1 + 1 + 5 + 5 + 7 + 3 = 22
    var n = never_set(5) + never_set<i32>(5)
    n += set_then_read(5) + set_then_read<i32>(5)
    n += either(7, 2, true) + either<i32>(7, 3, false)
    if !set_then_read(true) || set_then_read<bool>(false) {
        return 1
    }

    return n - 22
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe
