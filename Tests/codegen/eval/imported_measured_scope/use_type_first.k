// The name's number in lib.k is this file's `Big`: looked up here, the length
// was 64 and nothing said so.
struct Big {
    pub var a: [i64; 8]
}

import self::lib

fn main() -> i32 {
    var a: [u8; lib::SIZE]
    return a.size() as i32
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 2
