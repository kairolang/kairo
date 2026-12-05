// A global built in place in an imported module (lib.k) is whole before
// `main` runs, and the importer reads and writes it as it does any
// imported global: by name, and through a function of its own module.
// The importer's own global built in place runs as written too. Each
// module runs its globals in its own declaration order; between modules
// the language fixes only that every global is initialized before `main`,
// so nothing here depends on which module's globals run first. Both are
// destroyed after `main`.

import self::lib::*
import std::io::println

var mseq: i32 = 0

fn mstep(d: i32) -> i32 {
    mseq = mseq * 10 + d
    return d
}

var mine = PinS { p: Pin(mstep(3)), v: mstep(4) }

fn main() -> i32 {
    println(f"lib {lseq} {made.v} {made.p.v} {made_sum()}")
    println(f"main {mseq} {mine.v} {mine.p.v}")
    made.v += 5
    println(f"lib after {made_sum()}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d %t.o2.d && rm -f %t.exe %t.o2.exe
// RUN: %kairo %s -O0 -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// RUN: %kairo %s -O2 -o %t.o2.exe --cache-dir %t.o2.d
// RUN: %t.o2.exe | %FileCheck %s
// CHECK: lib 12 2 1 21
// CHECK-NEXT: main 34 4 3
// CHECK-NEXT: lib after 71
// CHECK-DAG: drop pin 3
// CHECK-DAG: drop pin 1
