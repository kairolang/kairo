// --remap-path-prefix rewrites the file name in the default message of a
// todo!() or unreachable!() with no message, the same as file!.

import std::io

fn main() -> i32 {
    io::println(file!)
    eval if defined!(UNREACHABLE) {
        unreachable!()
    }

    todo!()
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe %t.u.exe
// RUN: %kairo %s -o %t.exe --remap-path-prefix=%S=REMAP
// RUN: { not --crash %t.exe 2>&1 || true; } | %FileCheck %s --check-prefix=TODO --match-full-lines --implicit-check-not=%S
// RUN: %kairo %s -DUNREACHABLE -o %t.u.exe --remap-path-prefix=%S=REMAP
// RUN: { not --crash %t.u.exe 2>&1 || true; } | %FileCheck %s --check-prefix=UNREACHABLE --match-full-lines --implicit-check-not=%S
// TODO: REMAP/remap_path_prefix_todo.k
// TODO-NEXT: not yet implemented (REMAP/remap_path_prefix_todo.k:12:5)
// UNREACHABLE: REMAP/remap_path_prefix_todo.k
// UNREACHABLE-NEXT: entered unreachable code (REMAP/remap_path_prefix_todo.k:9:9)
