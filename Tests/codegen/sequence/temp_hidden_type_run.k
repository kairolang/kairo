// A temporary of a type that is private or protected in its class, where the
// type cannot be spelled: in another file, in the initializer of a file's
// variable, and in a function whose own signature names a nested type. The
// type itself, and a public type of a private one. Each stands beside a call or
// a checked division, which keep the temporaries of any other type in storage
// of their own.

import self::inputs::temp_hidden_type_lib::*
import std::io::println

class Mine {
    pub class Seen {
        pub var n: i32 = 4
    }

    priv class In {
        var n: i32

        fn In(self, n: i32) {
            self.n = n
        }

        fn op finally(self) {
            self.n = -100
        }

        pub fn num(const self) -> i32 {
            return self.n
        }
    }

    pub static fn mk(n: i32) -> In {
        return In(n)
    }

    pub fn Mine(self) { }

    fn own(self) -> i32 {
        return Mine::mk(9).num() / n(1)
    }
}

fn n(x: i32) -> i32 {
    return x
}

var sum      = Mine::mk(1).num() + n(2)
var division = Mine::mk(6).num() / n(2)

fn takes(const s: Mine::Seen) -> i32 {
    return Mine::mk(8).num() / n(2) + s.n
}

fn main() -> i32 {
    println(f"private {Own::mk(1).num() + n(2)} {Own::mk(8).num() / n(2)}")
    println(
        f"protected {Own::kept(1).num() + n(3)} {Own::kept(8).num() / n(4)}",
    )

    println(
        f"in a private one {Own::deep(1).num() + n(4)} {Own::deep(8).num() / n(1)}",
    )

    println(f"variables {sum} {division}")
    println(f"signature {takes(Mine::Seen())}")
    println(f"own {Mine().own()}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -w -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      private 3 4
// CHECK-NEXT: protected 4 2
// CHECK-NEXT: in a private one 5 8
// CHECK-NEXT: variables 3 3
// CHECK-NEXT: signature 8
// CHECK-NEXT: own 9
