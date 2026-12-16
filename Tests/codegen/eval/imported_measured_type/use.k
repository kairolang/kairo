// A constant or a field default another file writes measures that file's type,
// not one this file names.
import self::lib

struct Big {
    pub var a: [i64; 8]
}

class <eval P: lib::S> Held {
    pub fn Held(self) { }
    pub fn v(const self) -> usize {
        return P.v
    }
}

fn main() -> i32 {
    var a: [u8; lib::SIZE]
    var b: [u8; lib::THROUGH]
    var h                     = Held<lib::S { }>()
    return (a.size() + b.size() * 10 + h.v() * 100) as i32 // 2 + 20 + 200
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 222
