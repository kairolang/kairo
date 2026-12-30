// A byte takes 'x' and 'X'. '?' may follow a fill, an alignment and a width, and the width counts the quotes and
// escapes of what it writes.

import std::io::println

class Shown {
    pub fn repr(const self) -> string {
        return "R!"
    }
}

struct Pair {
    var x: i32
}

fn main() -> i32 {
    var b: byte = 0x2a as byte
    var s       = "a\n"
    var n: i32  = -42
    var p       = Pair { x: 1 }

    // CHECK: byte [2a] [2A] [0x2a] [0X2A] [  2A] [2a**]
    println(f"byte [{b:x}] [{b:X}] [{b:#x}] [{b:#X}] [{b:>4X}] [{b:*<4x}]")
    // CHECK-NEXT: text [   "a\n"] ["a\n"   ] [ "a\n"  ] [→→"a\n"] ["a\n"]
    println(f"text [{s:>8?}] [{s:8?}] [{s:^8?}] [{s:→>7?}] [{s:2?}]")
    // CHECK-NEXT: other ['c'  ] [ true ] [  -42] [  3.5] [  2a]
    println(f"other [{'c':5?}] [{true:^6?}] [{n:>5?}] [{3.5:>5?}] [{b:>4?}]")
    // CHECK-NEXT: repr [  "R!"] [Pair {{[{]}} x: 1 }   ] ["a\n"]
    println(f"repr [{Shown{}:>6?}] [{p:<16?}] [{s:?}]")

    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --strict-whitespace
