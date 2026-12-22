// An instance a member specialization covers instantiates that
// specialization alone: neither the method's own body nor a less specific
// specialization is compiled for arguments it does not take.

import std::io::println

class <T> G {
    fn <U> own(self) -> i32 {
        eval assert sizeof U == 4, "own body takes a 4 byte U"
        return 1
    }

    fn <U> both(self) -> i32 { return 1 }
}

extend G<u8> {
    fn <U> own(self) -> i32 { return sizeof U as i32 }

    fn <U> both(self) -> i32 {
        eval assert sizeof U == 4, "u8 body takes a 4 byte U"
        return 2
    }
}

extend G<u8> {
    fn <> both<i64>(self) -> i32 { return 3 }
}

fn main() -> i32 {
    println(f"own {G<u8>().own<i64>()} {G<i32>().own<i32>()}")
    println(f"both {G<u8>().both<i64>()} {G<u8>().both<i32>()} {G<i32>().both<i64>()}")
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK: own 8 1
// CHECK-NEXT: both 3 2 1
