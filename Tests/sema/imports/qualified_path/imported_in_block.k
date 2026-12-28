// An import written in one function's block is an import of the module by the
// file: no R079W for full paths elsewhere.

fn say() {
    import std::io
    io::println("z")
}

fn main() -> i32 {
    std::io::println("a")
    std::io::println("b")
    std::io::println("c")
    std::io::println("d")
    say()
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo %s --type-check-only 2>&1 | %FileCheck %s --allow-empty
// CHECK-NOT: R079
