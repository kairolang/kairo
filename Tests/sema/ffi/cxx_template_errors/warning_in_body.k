ffi "c++" import "inputs/warns.h"

class Bag {
    pub var n: i32 = 3
    fn Bag(self) = default
}

fn pick(go: bool) -> i32 {
    var b = Bag()
    return if go => size_class(b) else => 7
}

fn main() -> i32 {
    return pick(false)
}

// --- lit wiring ---
// A C++ template whose body only warns when it is instantiated: still a
// warning, at its place in the header, and the program links.
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d > %t.out 2>&1
// RUN: %FileCheck %s --input-file=%t.out --implicit-check-not="error ["
// RUN: %t.exe; test $? -eq 7
//
// CHECK: warns.h:4:{{[0-9]+}}: warning [C{{[0-9]+}}W]:
