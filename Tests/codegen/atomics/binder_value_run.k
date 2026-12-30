// A binder over an atomic field is the one value the match read: a write to the
// field changes neither it nor what a pointer to it reads.
import std::io::println

struct P { var a: atomic i64 = 1; var b: i64 = 2 }

fn twice(s: *P) {
    match *s {
        case P(const a, const b) {
            var *at   = const &a
            var first = a
            s->a = 5
            println(f"{first} {a} {*at} {b} {s->a}")
        }
    }
}

fn main() -> i32 {
    var s = P()
    twice(&s)
    twice(&s)
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      1 1 1 2 5
// CHECK-NEXT: 5 5 5 2 5
