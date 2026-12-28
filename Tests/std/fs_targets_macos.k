// std::fs type-checks for macOS.

import std::fs

fn main() -> i32 {
    var text = fs::read_to_string("a") ?? ""
    if !fs::write("b", text.bytes()) {
        return 1
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-aarch64-macosx
// RUN: %kairo --type-check-only --target aarch64-macos %s
