// The temporaries of an f-string's holes live until its value is built, and end
// there, last made first: before the call that takes the text, before the
// other arguments are made, and before a declaration's variable is read.

import std::io

class Note {
    var n: i32

    fn Note(self, n: i32) {
        self.n = n
    }

    fn op finally(self) {
        io::println(f"end {self.n}")
    }

    fn id(const self) -> i32 {
        return self.n
    }
}

fn show(const text: string, n: i32) {
    io::println(f"{text} then {n}")
}

fn main() -> i32 {
    show(f"{Note(1).id()} {Note(2).id()} {Note(3).id()}", Note(4).id())
    var s = f"{Note(5).id()} {Note(6).id()} {Note(7).id()}"
    io::println(s)
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      end 3
// CHECK-NEXT: end 2
// CHECK-NEXT: end 1
// CHECK-NEXT: 1 2 3 then 4
// CHECK-NEXT: end 4
// CHECK-NEXT: end 7
// CHECK-NEXT: end 6
// CHECK-NEXT: end 5
// CHECK-NEXT: 5 6 7
