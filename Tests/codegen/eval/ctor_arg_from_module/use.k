// The constructor of another file's struct in a generic value argument: the
// type `here` returns is the one this file names, by a call or by braces.
import self::lib

fn main() -> i32 {
    var a: lib::Board<lib::Cell(17, 10)>           = lib::here()
    var b: lib::Board<lib::Cell { row: 1, col: 3 }> = a
    var c: lib::Board<lib::Cell(18, 10)>           = b
    var d: lib::Pick<lib::Mix { a: 17, b: 105 }>   = lib::Pick<lib::Mix(7)>()
    var m                                          = lib::Mix(7)
    if d.a() != m.a || d.b() != m.b {
        return 1
    }

    return c.at() + lib::Board<lib::Cell(2, 5)>().at() // 13 + 2
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 15
