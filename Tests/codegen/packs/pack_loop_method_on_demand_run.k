// A method with no return type is typed where it is first called. In a loop over
// the type pack of its class `T` is the current argument's type; in the method it is
// still the whole list, also when the loop is what calls it first.

import std::io

class <...U> Seq {
    pub var n: i32 = 0

    fn Seq(self, k: i32) {
        self.n = k
    }
}

fn <...U> make(k: i32) -> Seq<U...> {
    return Seq<U...>(k)
}

class <...T> Pair {
    fn Pair(self) { }

    fn go(self, ...xs: T) {
        for x in xs {
            var s = self.made()
            io::println(f"{s.n}")
        }
    }

    fn made(self) = make<T>(7)
}

fn main() -> i32 {
    var p = Pair<i32, string>()
    p.go(1, "a")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -A SC514 -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK:      7
// CHECK-NEXT: 7
