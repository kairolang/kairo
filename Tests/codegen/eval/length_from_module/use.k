// `[i32; lib::field(2)]` is one type in the file that declares the function
// and in one that imports it, after the body it runs was lowered: a class's
// eval field, a defaulted argument, a generic class.
import self::lib

fn last(const p: [i32; 4]) -> i32 {
    return p[3]
}

fn main() -> i32 {
    var x: [i32; lib::field(2)] = [1, 2, 3]
    var y: [i32; lib::dflt(2)]  = [1, 2, 4]
    var z: [i32; lib::inst(3)]  = [1, 2, 5]
    var v: [i32; lib::field(3)] = [1, 2, 3, 6]
    var w: [i32; lib::dflt(3)]  = [1, 2, 3, 7]
    return lib::a(x) + lib::b(y) + lib::c(z) + last(v) + last(w) // 3 + 4 + 5 + 6 + 7
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 25
