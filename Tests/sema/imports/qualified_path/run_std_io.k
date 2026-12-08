// std::io::println with no import, compiled and run.

fn main() -> i32 {
    std::io::println("hello from std::io")
    var n = self::lib::shapes::twice(21)
    std::io::println(f"{n}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK: hello from std::io
// CHECK-NEXT: 42
