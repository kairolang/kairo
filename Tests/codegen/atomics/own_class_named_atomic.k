// A program may call a class of its own Atomic; an `atomic T` beside it keeps the
// library's methods.

import std::io::println

class <T> Atomic {
    priv var _held: T

    pub fn Atomic(self, held: T) {
        self._held = held
    }

    pub fn load(const self) -> T {
        return self._held
    }

    pub fn store(self, held: T) {
        self._held = held
    }
}

fn main() -> i32 {
    var a: Atomic<i32> = Atomic(3)
    var n: atomic i32  = 40
    a.store(a.load() + 1)
    n.fetch_add(a.load(), .Relaxed)
    println(f"{a.load()} {n.load()}")
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK: 4 44
