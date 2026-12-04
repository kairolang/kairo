// An assignment evaluates its target first, then the value, then stores
// (operators.mdx, "Evaluation order"). A target whose index is a plain
// local that the value writes by name indexes with the old value: C++17
// would run the value first and store through the new index.
import std::io

fn main() -> i32 {
    var arr: [i32; 4] = [0, 0, 0, 0]
    var i             = 1
    arr[i] = ({ i = 2; 7; })
    io::println(f"assign: {arr[1]} {arr[2]} i={i}")

    var b: [i32; 4] = [0, 0, 0, 0]
    var j           = 0
    b[j] = j++ + 4
    io::println(f"increment: {b[0]} {b[1]} j={j}")

    var m: [i32; 4] = [1, 1, 1, 1]
    var k           = 2
    m[k] += ({ k = 3; 5; })
    io::println(f"compound: {m[2]} {m[3]} k={k}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe %t.o2.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d/o0
// RUN: %t.exe | %FileCheck %s --check-prefix=OUT --match-full-lines
// RUN: %kairo %s -O2 -o %t.o2.exe --cache-dir %t.d/o2
// RUN: %t.o2.exe | %FileCheck %s --check-prefix=OUT --match-full-lines
// OUT: assign: 7 0 i=2
// OUT-NEXT: increment: 4 0 j=1
// OUT-NEXT: compound: 6 1 k=3
