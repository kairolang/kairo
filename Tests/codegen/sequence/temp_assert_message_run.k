// The temporaries of an `assert`'s message live until the message is printed,
// and those of its condition until the statement ends.

import std::io::println

fn say(const s: string) {
    println(s)
}

class D {
    var b: [i32; 4]
    fn D(self, n: i32) {
        self.b = [n, n, n, n]
    }

    fn op finally(self) {
        self.b[0] = -100
        say("ended")
    }

    fn all(const self) -> [const i32;] {
        return self.b
    }
}

fn n(x: i32) -> i32 {
    return x
}

fn head(s: [const i32;], k: i32) -> i32 {
    return s[0]
}

fn why(s: [const i32;], k: i32) -> string {
    return f"first is {s[0]}"
}

fn main() -> i32 {
    assert head(D(1).all(), n(2)) == 1, why(D(3).all(), n(4))
    say("held")
    assert head(D(5).all(), n(6)) == 6, why(D(7).all(), n(8))
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -w -o %t.exe
// RUN: %t.exe > %t.out 2> %t.err; test $? -eq 134
// RUN: %FileCheck %s --check-prefix=OUT --match-full-lines < %t.out
// RUN: %FileCheck %s --check-prefix=ERR < %t.err
// OUT: ended
// OUT-NEXT: held
// OUT-NOT: ended
// ERR: first is 7
