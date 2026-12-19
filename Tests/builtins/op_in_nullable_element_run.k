// `x in v` on a vector of a nullable element.

fn main() -> i32 {
    var v: [i32?] = [1, null]
    var n: i32? = null
    var two: i32? = 2
    if !(n in v) || two in v {
        return 10
    }

    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.o2.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
// RUN: %kairo %s -O2 -o %t.o2.exe --cache-dir %t.d
// RUN: %t.o2.exe
