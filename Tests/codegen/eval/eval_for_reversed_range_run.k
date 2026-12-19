// An `eval for` over a range whose upper bound is below the lower one holds
// nothing: zero copies, as a run-time `for` gives. An equal pair is empty too,
// and an inclusive range with equal bounds is one copy.

eval LO = 3
eval fn hi_of(x: i32) -> i32 { return x - 3 }

fn count_half() -> i32 {
    var n: i32 = 0
    eval for i in 3..0 { n += 1 }
    eval for i in 3..3 { n += 1 }
    eval for i in -1..-3 { n += 1 }
    eval for i in LO..hi_of(3) { n += 1 }
    return n
}

fn count_incl() -> i32 {
    var n: i32 = 0
    eval for i in 3..=0 { n += 1 }
    eval for i in 3..=2 { n += 1 }
    eval for i in -1..=-3 { n += 1 }
    return n
}

fn main() -> i32 {
    var a = count_half()
    var b = count_incl()
    var one: i32 = 0
    eval for i in 3..=3 { one += 1 }
    var fwd: i32 = 0
    eval for i in -3..-1 { fwd += 1 }
    eval for i in 0..=3 { fwd += 1 }
    var u: u32 = 0
    eval for i in 5u32..2u32 { u += 1 }
    if a != 0 { return 1 }
    if b != 0 { return 2 }
    if one != 1 { return 3 }
    if fwd != 6 { return 4 }
    if u != 0 { return 5 }
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe
