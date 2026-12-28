// The ways a generic body turns a nullable value into its value type, at an
// instance each: a fallback, an unwrap, and a check of a named copy.

import std::io

class <T> Bag {
    pub var many: [T]
    pub var last: T
    fn Bag(self, v: T) {
        self.last = v
    }

    fn refill(self, d: T) {
        self.last = self.many.pop() ?? d
    }
}

fn <T> fallback(@inout xs: [T], d: T) -> T {
    return xs.pop() ?? d
}

fn <T> unwrapped(@inout xs: [T]) -> T {
    return unwrap!(xs.pop())
}

fn <T> checked(@inout xs: [T], d: T) -> T {
    var x = xs.pop()
    if x? {
        return x
    }

    return d
}

fn <T> kept(@inout xs: [T]) -> T? {
    return xs.pop()
}

fn <T> each(@inout xs: [T]) -> yield T {
    var x = xs.pop()
    if x? {
        yield x
    }
}

fn main() -> i32 {
    var xs: [i32] = [1, 2, 3, 4, 5]
    var b         = Bag<i32>(0)
    b.refill(7)
    std::println(
        f"{fallback(&xs, 0)} {unwrapped(&xs)} {checked(&xs, 0)} {kept(&xs) ?? 0} {b.last}",
    )

    for x in each(&xs) {
        std::println(f"{x}")
    }

    std::println(f"{fallback(&xs, 8)} {checked(&xs, 9)}")
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe && %t.exe | %FileCheck %s
// CHECK:      5 4 3 2 7
// CHECK-NEXT: 1
// CHECK-NEXT: 8 9
