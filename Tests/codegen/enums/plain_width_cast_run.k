// The same casts compile and read the same values whether the compiler
// stores a closed plain enum in a byte (Small) or, once a variant passes
// 255, in two (Big): the source names the integer it wants, never the word.
import std::io

enum Small { A, B, C = 200 }
enum Big { A, B, C = 300 }

fn small(e: Small) -> string = f"{e as u32} {e as i32} {e as u64} {e as u16}"
fn big(e: Big) -> string = f"{e as u32} {e as i32} {e as u64} {e as u16}"

fn main() -> i32 {
    io::println(f"Small {sizeof(Small)} {small(Small::B)} {small(Small::C)}")
    io::println(f"Big {sizeof(Big)} {big(Big::B)} {big(Big::C)}")
    var n: u8 = Small::C as u8
    io::println(f"byte {n}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      Small 1 1 1 1 1 200 200 200 200
// CHECK-NEXT: Big 2 1 1 1 1 300 300 300 300
// CHECK-NEXT: byte 200
