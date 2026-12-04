// A fixed array whose length depends on a generic parameter is viewed as
// its slice in the generic body, each instance with its own length: the
// members (`size`, `is_empty`, `reverse`), the view's operators (`==`,
// `in`) and the conversion to a slice. Viewing a local array as a slice
// leaves it live, whatever its element: an instance whose element is
// move-only still reads the array after the view.

import std::io

class Token {
    var id: i32

    fn Token(self, id: i32) {
        self.id = id
    }

    @move fn Token(self, other: Self) {
        self.id = other.id
    }
}

fn <T> take(s: [const T;]) -> usize {
    return s.size()
}

fn <eval N: usize> grown() -> usize {
    var a: [i32; N + 1] = [1, 2, 3]
    if a.is_empty() {
        return 0
    }

    return a.size()
}

fn <eval N: usize> same(v: i32) -> bool {
    var a: [i32; N] = [v, 2, 3]
    var b: [i32; N] = [1, 2, 3]
    return a == b && 3 in a
}

fn <eval N: usize> reversed_sum() -> i32 {
    var a: [i32; N] = [1, 2, 3]
    a.reverse()
    const s: [const i32;] = a
    return s[0] * 100 + a[2]
}

fn <T> views(v: T, w: T) -> usize {
    var a: [T; 2] = [v, w]
    var s: [const T;] = a
    var t: [T;] = a
    return s.size() + t.size() + take<T>(a) + a.size()
}

fn <T> kept(v: T, w: T) -> usize {
    var a: [T; 2] = [v, w]
    const s: [const T;] = a
    return s.size() * 10 + a.size()
}

fn main() -> i32 {
    io::println(f"grown {grown<2>()}")
    io::println(f"same {same<3>(1)} {same<3>(7)}")
    io::println(f"reversed {reversed_sum<3>()}")
    io::println(f"views {views(1.5, 2.5)} {views(1, 2)}")
    io::println(f"kept {kept(Token(4), Token(5))}")
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      grown 3
// CHECK-NEXT: same true false
// CHECK-NEXT: reversed 301
// CHECK-NEXT: views 8 8
// CHECK-NEXT: kept 22
