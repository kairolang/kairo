// An extension of an imported bounded class, declared in a third file,
// inherits the class's bound: twice.k's `extend <K> Box<K>` calls `loud`
// on K, and this file calls it on a `Box<Dog>`.

import self::box::*
import self::twice::*

class Dog impl Loud {
    pub fn loud(const self) -> i32 = 21
}

fn main() -> i32 {
    var b = Box<Dog>(Dog())
    return b.twice() - 42
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
