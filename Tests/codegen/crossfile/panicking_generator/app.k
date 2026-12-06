import lib::*

fn total(n: i32) panic -> i32 {
    var s: i32 = 0
    for x in doubled(n) { s += x }
    return s
}

fn main() -> i32 {
    var s: i32 = 0
    try { for x in entries(3) { s += x } } catch { return 1 }
    if s != 3 { return 2 }
    try { for x in entries(9) { s += x } } catch e: IOError { s = s * 10 + e.code }
    if s != 63 { return 3 }
    if (try total(3) catch => -1) != 6 { return 4 }
    if (try total(9) catch e: IOError => e.code) != 3 { return 5 }
    var d = Dir(4)
    s = 0
    try { for x in d { s += x } } catch e: IOError { s += e.code } catch e: Closed { return 6 }
    if s != 8 { return 7 }
    var shut = Dir(-1)
    try { for x in shut { return 8 } } catch e: IOError { return 9 } catch e: Closed { s = 0 }
    if s != 0 { return 10 }
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
