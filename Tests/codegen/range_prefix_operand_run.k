// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK: hello w
// CHECK-NEXT: hello wo
// CHECK-NEXT: 1,2,3
// CHECK-NEXT: 1,2,3,4
import std::io

fn main() -> i32 {
    var s = "hello world"
    var j: usize = 8
    io::println(s[..j - 1])
    io::println(s[..=j - 1])
    var v = [1, 2, 3, 4, 5]
    io::println(f"{v[..j - 5][0]},{v[..j - 5][1]},{v[..j - 5][2]}")
    var w = v[..=j - 5]
    io::println(f"{w[0]},{w[1]},{w[2]},{w[3]}")
    return 0
}
