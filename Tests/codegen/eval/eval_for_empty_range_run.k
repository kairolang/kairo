// An 'eval for' over a range whose end is below its start expands no copy,
// with '..' and '..=', over signed and unsigned integers, and the program
// compiles at once. A range that is not empty keeps all its values.

eval U3: u64 = 3
eval U0: u64 = 0
eval LO: i8  = -1
eval HI: i8  = -3

fn main() -> i32 {
    var copies = 0
    eval for i in 3..0 {
        copies += 1
    }

    eval for i in 3..=0 {
        copies += 1
    }

    if copies != 0 {
        return 1
    }

    eval for i in U3..U0 {
        copies += 1
    }

    eval for i in U3..=U0 {
        copies += 1
    }

    if copies != 0 {
        return 2
    }

    eval for i in LO..HI {
        copies += 1
    }

    eval for i in LO..=HI {
        copies += 1
    }

    if copies != 0 {
        return 3
    }

    // -3, -2, -1
    var s = 0
    eval for i in HI..=LO {
        copies += 1
        s += i as i32
    }

    if copies != 3 || s != -6 {
        return 4
    }

    // one value, and none
    eval for i in 0..=0 {
        copies += 1
    }

    eval for i in 0..0 {
        copies += 1
    }

    if copies != 4 {
        return 5
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: timeout 60 %kairo %s -o %t.exe
// RUN: %t.exe
