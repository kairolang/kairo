// An eval fn's body names the types it declares where the length is above it.
var a: [i32; alias(3)] = [1, 2, 3]
var b: [i32; local(4)] = [1, 2, 3, 4]
var c: [i32; inner(5)] = [1, 2, 3, 4, 5]

eval fn alias(x: usize) -> usize {
    type L = usize
    var n: L = x
    return n
}

eval fn local(x: usize) -> usize {
    struct P {
        var v: usize
    }

    var p: P = P { v: x }
    return p.v
}

eval fn inner(x: usize) -> usize {
    type L = u8
    var n: L = 1
    if x > 2 {
        type L = usize
        var m: L = 256 + x
        return m - 256 * (n as usize)
    }

    return 0
}

fn t(const x: [i32; 3], const y: [i32; 4], const z: [i32; 5]) -> i32 {
    return x[2] + y[3] + z[4]
}

fn main() -> i32 {
    return t(a, b, c) // 3 + 4 + 5
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe; test $? -eq 12
