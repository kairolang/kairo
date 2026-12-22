// A macro import inside a block is seen in that block only: after the `}`
// the file's own import of the name is back, a name only the block imported is
// unknown (R013E), and so is the block's module alias.

import std::io::println
import ba::{m!}

fn inner() -> i32 {
    import bb::{m!}
    return m!()
}

fn main() -> i32 {
    println(f"{inner()} {m!()}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -I %S/inputs/macro_block_import -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK: 2 1
// RUN: { %kairo %S/inputs/macro_block_import/after.k -I %S/inputs/macro_block_import --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=AFTER
// AFTER: after.k:9:{{[0-9]+}}: error [R013E]
// AFTER: after.k:10:{{[0-9]+}}: error [R013E]
// AFTER: after.k:11:{{[0-9]+}}: error [R013E]
