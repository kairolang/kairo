// A private `eval` constant or `eval fn` declared in both branches of a
// module-level `eval if` belongs to its file. An importer of an importer
// reaches the module through a re-export and a wildcard import, declares
// privates of the same names itself, and none of them collide: the
// untaken branch declares nothing and the taken branch's privates are not
// visible here. Holds for a condition decided by -D and for one decided by
// a type fact, and across a cache shared by both -D states.

import a::*
import b
import b::*
import std::io

priv eval K = 9
priv eval W = 11
eval fn kf() -> i32 {
    return 1
}

fn main() -> i32 {
    io::println(
        f"{bval()} {b::a::val()} {val()} {ak()} {K} {W} {kf()} {width() == (sizeof usize as i32) * 8}",
    )

    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.big.exe
// RUN: %kairo %s -I %S/inputs --type-check-only 2>&1 | %FileCheck %s --check-prefix=DIAG --allow-empty
// RUN: %kairo %s -I %S/inputs -o %t.exe --cache-dir %t.d 2>&1 | %FileCheck %s --check-prefix=DIAG --allow-empty
// RUN: %t.exe | %FileCheck %s --check-prefix=SMALL
// RUN: %kairo %s -I %S/inputs -DBIG -o %t.big.exe --cache-dir %t.d 2>&1 | %FileCheck %s --check-prefix=DIAG --allow-empty
// RUN: %t.big.exe | %FileCheck %s --check-prefix=BIG
// RUN: rm -f %t.exe
// RUN: %kairo %s -I %S/inputs -o %t.exe --cache-dir %t.d 2>&1 | %FileCheck %s --check-prefix=DIAG --allow-empty
// RUN: %t.exe | %FileCheck %s --check-prefix=SMALL
// DIAG-NOT: error [
// SMALL: 35 11 11 1 9 11 1 true
// BIG: 58 22 22 2 9 11 1 true
