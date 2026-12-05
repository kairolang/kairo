// A returned `@inout` parameter of a MOVE type is moved out of the
// caller's object, not copied: the move constructor runs and leaves the
// caller's value as it says.

import std::io

class Task {
    pub var id: i32 = 0
    fn Task(self, id: i32) { self.id = id }
    @move fn Task(self, other: Self) { self.id = other.id; other.id = 0 }
}

fn take(@inout v: Task) -> Task { return v }

fn main() -> i32 {
    var t = Task(7)
    var r = take(&t)
    io::println(f"{r.id}")
    t = Task(3)
    io::println(f"{t.id}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --check-prefix=OUT --match-full-lines
// OUT: 7
// OUT: 3
