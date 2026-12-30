// A pointer into a temporary of a C-style `for` header is read in the body
// and in the step: the temporary lives until the loop ends, and ends once.

import std::io::println

var ended: i32 = 0

class Owner {
    var n: i32

    fn Owner(self, n: i32) {
        self.n = n
    }

    fn at(self) -> *i32 {
        return &self.n
    }

    fn op finally(self) {
        self.n = -1
        ended += 1
    }
}

fn count() -> i32 {
    var turns = 0
    for var p = Owner(4).at(); *p > 0 && ended == 0; *p -= 1 {
        turns += 1
    }

    return turns
}

fn leaves_early() -> i32 {
    for var p = Owner(7).at(); *p > 0; *p -= 1 {
        return *p
    }

    return 0
}

fn main() -> i32 {
    var turns = count()
    var early = leaves_early()
    println(f"{turns} {early} {ended}")
    return if (turns == 4 && early == 7 && ended == 2) => 0 else => 1
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -w -O0 -o %t.exe --cache-dir %t.d
// RUN: %t.exe
// RUN: rm -f %t.exe
// RUN: %kairo %s -w -O2 -o %t.exe --cache-dir %t.d
// RUN: %t.exe
