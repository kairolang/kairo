// A closure in a C-style `for`'s init has a body of its own: a small
// closure a local of that body holds is called by its own name, as it is in
// any other function.

@no_inline
fn steps(n: i32) -> i32 {
    var total = 0
    for var f = fn (k: i32) -> i32 {
        var add = fn (x: i32) -> i32 { return x + k }
        return add(1) + add(2)
    }; total < 20; total += f(n) { }
    return total
}

fn main() -> i32 { return steps(4) }   // 11, then 22

// --- lit wiring ---
// RUN: { %kairo %s --print-ir-no-deps 2>&1 || true; } | %FileCheck %s
// CHECK: __kairo_cl_add
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 22
