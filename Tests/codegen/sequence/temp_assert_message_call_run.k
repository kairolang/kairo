// The message of an `assert` that is one plain call, or an `if` that chooses
// between two: the temporary the text points into is there until the text is
// printed. A message is not evaluated, and ends nothing, where the condition
// holds.

import std::io::println

fn say(const s: string) {
    println(s)
}

class D {
    var s: string

    fn D(self, n: i32) {
        self.s = f"message {n}, which is long enough to be on the heap"
    }

    fn op finally(self) {
        self.s.clear()
        self.s.push_string("no longer here, in as many bytes as the message had")
        say("ended")
    }

    fn text(const self) -> string {
        return self.s[0..]
    }
}

class <T> Owner {
    var of: T
    var n:  i32

    fn Owner(self, of: T, n: i32) {
        self.of = of
        self.n  = n
    }

    fn check(const self, ok: bool) {
        assert ok, D(self.n).text()
    }
}

fn check(ok: bool, argc: i32) {
    if argc < 3 {
        assert ok, D(4).text()
    } else if argc == 3 {
        assert ok, if ok => D(5).text() else => D(6).text()
    } else {
        Owner<i64>(1, 7).check(ok)
    }
}

fn main(argc: i32) -> i32 {
    check(true, 1)
    check(true, 3)
    check(true, 4)
    say("held")
    if argc > 1 {
        check(false, argc)
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -w -o %t.exe
// RUN: %t.exe a > %t.o1 2> %t.e1; test $? -eq 134
// RUN: %t.exe a b > %t.o2 2> %t.e2; test $? -eq 134
// RUN: %t.exe a b c > %t.o3 2> %t.e3; test $? -eq 134
// RUN: %FileCheck %s --check-prefix=OUT < %t.o1
// RUN: %FileCheck %s --check-prefix=OUT < %t.o2
// RUN: %FileCheck %s --check-prefix=OUT < %t.o3
// RUN: %FileCheck %s --check-prefix=CALL --match-full-lines < %t.e1
// RUN: %FileCheck %s --check-prefix=ARM --match-full-lines < %t.e2
// RUN: %FileCheck %s --check-prefix=INST --match-full-lines < %t.e3
// OUT-NOT: ended
// OUT: held
// OUT-NOT: ended
// CALL: kairo: assertion failed at {{.*}}: assert ok: message 4, which is long enough to be on the heap
// ARM: kairo: assertion failed at {{.*}}: assert ok: message 6, which is long enough to be on the heap
// INST: kairo: assertion failed at {{.*}}: assert ok: message 7, which is long enough to be on the heap
