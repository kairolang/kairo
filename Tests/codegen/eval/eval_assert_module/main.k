// An imported module's file-scope, module-body and record-body assertions
// hold: the program builds and runs. lib.k is not this program's root, and
// none of them is a top-level statement of it.
import lib

fn main() -> i32 {
    var p = lib::Pair{a: 1, b: 2}
    if lib::sum(p) != 3 {
        return 1
    }

    if lib::inner::three() != 3 {
        return 2
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
