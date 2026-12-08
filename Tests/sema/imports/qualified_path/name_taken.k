// When the name the import would bind already means something in the file,
// the import would collide with it: R079W still asks, with no fix-it.

fn io() -> i32 {
    return 0
}

fn main() -> i32 {
    std::io::println("a")
    std::io::println("b")
    std::io::println("c")
    std::io::println("d")
    return io()
}

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo %s --type-check-only 2>&1 \
// RUN:   | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="warning [" --implicit-check-not=fix-it
// CHECK: name_taken.k:12:5: warning [R079W]: 'std::io' is named by its full path 4 times in this file, with no import of it
