// A path through a `pub` block imports; the block's own file still uses its
// `priv` block; a file of the same module steps through a `prot` block.

import std::io
import pb_src::open::h
import pb_src::own

fn main() -> i32 {
    io::println(f"{h()} {own()}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -I %S/inputs -o %t.exe 2>&1 | %FileCheck %s --check-prefix=DIAG --allow-empty
// RUN: %t.exe | %FileCheck %s
// RUN: %kairo --type-check-only %S/inputs/pm/pm_user.k 2>&1 | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: error [
// CHECK: 3 3
