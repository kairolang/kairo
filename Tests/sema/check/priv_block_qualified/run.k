// A qualified name through a `pub` block compiles and runs; the block's
// own file still uses its `priv` block; a file of the same module reaches
// through a `prot` block.

import std::io
import qb_src
import qm::qm_user

fn main() -> i32 {
    io::println(f"{qb_src::open::h()} {qb_src::own()} {qm_user::reach()}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -I %S/inputs -o %t.exe 2>&1 | %FileCheck %s --check-prefix=DIAG --allow-empty
// RUN: %t.exe | %FileCheck %s
// RUN: %kairo --type-check-only %S/inputs/qm/qm_user.k 2>&1 | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: error [
// CHECK: 3 7 15
