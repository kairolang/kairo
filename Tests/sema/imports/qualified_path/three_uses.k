// Three uses of one module by its full path are still silent.

fn main() -> i32 {
    std::io::println("a")
    std::io::print("b")
    std::io::println("c")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo %s --type-check-only 2>&1 \
// RUN:   | %FileCheck %s --allow-empty --implicit-check-not="error [" --implicit-check-not="warning ["
