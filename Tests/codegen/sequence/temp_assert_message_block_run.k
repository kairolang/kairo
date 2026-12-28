// The message of an `assert` that is one call with two effects, or an `if`
// with such a call in an arm: a view the call leaves is read when the message
// is printed, and the temporary it points into is still there.

import std::io::println

fn say(const s: string) {
    println(s)
}

class D {
    var b: [i32; 4]
    var s: string

    fn D(self, n: i32) {
        self.b = [n, n, n, n]
        self.s = f"message {n}, which is long enough to be on the heap"
    }

    fn op finally(self) {
        self.b[0] = -100
        self.s    = "no longer here, in as many bytes as the message had"
        say("ended")
    }

    fn all(const self) -> [const i32;] {
        return self.b
    }

    fn text(const self) -> string {
        return self.s[0..]
    }
}

fn n(x: i32) -> i32 {
    return x
}

fn pick(const s: string, k: i32) -> string {
    return s[0..]
}

fn head(s: [const i32;], k: i32) -> i32 {
    return s[0]
}

fn check(k: i32, arm: bool) {
    if arm {
        assert k == 3, if (k == 4) => (pick(D(k).text(), n(2))) else => "no"
    } else {
        assert k == 3, pick(D(k).text(), n(2))
    }
}

fn main(argc: i32) -> i32 {
    check(3, false)
    check(3, true)
    say("held")
    check(head(D(4).all(), n(1)), argc > 1)
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -w -o %t.exe
// RUN: %t.exe > %t.out 2> %t.err; test $? -eq 134
// RUN: %FileCheck %s --check-prefix=OUT < %t.out
// RUN: %FileCheck %s --check-prefix=ERR < %t.err
// RUN: %t.exe arm > %t.arm 2>&1; test $? -eq 134
// RUN: %FileCheck %s --check-prefix=ERR < %t.arm
// RUN: %FileCheck %s --check-prefix=OUT < %t.arm
// OUT-NOT: ended
// OUT: held
// OUT-NOT: ended
// ERR: message 4, which is long enough to be on the heap
