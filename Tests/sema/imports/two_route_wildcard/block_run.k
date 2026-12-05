// A wildcard or brace import whose path ends at a module block takes the
// block's declarations, from every opening of it in the file.

import std::io
import tr_blk::inner::*
import tr_blk::inner::{val as first}

fn main() -> i32 {
    io::println(f"{val()} {BK} {val2()} {first()}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -I %S/inputs -o %t.exe 2>&1 | %FileCheck %s --check-prefix=DIAG --allow-empty
// RUN: %t.exe | %FileCheck %s
// DIAG-NOT: error [
// CHECK: 4 3 20 4
