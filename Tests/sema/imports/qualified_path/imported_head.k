// A path whose first name an import binds goes through that import, so it
// is never counted: five uses after `import std` are silent.

import std

fn main() -> i32 {
    std::io::println("a")
    std::io::println("b")
    std::io::println("c")
    std::io::println("d")
    std::io::println("e")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo %s --type-check-only 2>&1 \
// RUN:   | %FileCheck %s --allow-empty --implicit-check-not="error [" --implicit-check-not="warning ["
