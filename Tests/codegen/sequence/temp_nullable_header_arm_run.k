// A generator's argument in one arm of a `for` header's `if` that becomes a
// nullable on its way in: the nullable is what the generator keeps reading, so
// it lives until the loop ends. Only the arm that ran built one.

import std::io::println

class D {
    var n: i32

    fn D(self, n: i32) {
        self.n = n
    }

    @move fn D(self, other: Self) {
        self.n  = other.n
        other.n = -other.n
    }

    fn op finally(self) {
        if self.n > 0 {
            println(f"~{self.n}")
        }

        self.n = -100
    }
}

fn each(const t: D?) -> yield i32 {
    if t != null {
        yield t.n
        yield t.n * 10
    }
}

fn walk(first: bool) {
    for v in if (first) => (each(D(1))) else => each(D(2)) {
        println(f"{v}")
    }

    println("walked")
}

fn main() -> i32 {
    walk(true)
    walk(false)
    return 0
}

// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK:      {{^}}1{{$}}
// CHECK-NEXT: {{^}}10{{$}}
// CHECK-NEXT: ~1
// CHECK-NEXT: walked
// CHECK-NEXT: {{^}}2{{$}}
// CHECK-NEXT: {{^}}20{{$}}
// CHECK-NEXT: ~2
// CHECK-NEXT: walked
