// std::fs type-checks wherever there is a file system: Windows, WASI, UEFI
// and a legacy BIOS (macOS: fs_targets_macos.k).

import std::fs

fn main() -> i32 {
    var none: [u8]
    var bytes      = fs::read("a") ?? none
    var text       = fs::read_to_string("a") ?? ""
    if !fs::write("b", bytes) || !fs::write("c", text.bytes()) {
        return 1
    }

    try {
        fs::try_write("b", fs::try_read("a"))
        fs::try_write("c", fs::try_read_to_string("a").bytes())
    } catch e: fs::NotFound {
        return 2
    } catch {
        return 3
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-windows-gnu, sysroot-wasm32-wasi, sysroot-x86_64-uefi
// RUN: %kairo --type-check-only --target x86_64-windows-gnu %s
// RUN: %kairo --type-check-only --target wasm32-wasi %s
// RUN: %kairo --type-check-only --target x86_64-unknown-uefi %s
// RUN: %kairo --type-check-only --target i386-unknown-none %s
