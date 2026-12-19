// An array of a run-time length declared by the header of a C-style `for`:
// declared once ahead of the loop, its extent read once, read and written by
// the condition, the update and the body, and destroyed when the loop ends,
// by its condition, a `break` or a `return`.

import std::io

var reads: i32 = 0

@no_inline
fn len_of(x: usize) -> usize {
    reads += 1
    return x
}

class Cell {
    var v: i64

    fn Cell(self) {
        self.v = 7
    }

    @copy fn Cell(self, const other: Self) = delete

    fn op finally(self) {
        io::println(f"gone {self.v}")
    }
}

fn first_over(n: usize, lim: i64) -> i64 {
    for var c: [Cell; n]; true; ++c[0].v {
        if c[0].v > lim {
            return c[0].v
        }
    }

    return 0
}

fn main() -> i32 {
    for var a: [i32; len_of(3)]; a[0] < 3; ++a[0] {
        if a[0] == 1 {
            continue
        }

        io::println(f"turn {a[0]} of {a.size()}")
    }

    for var b = [5i32; len_of(2)]; b[1] > 0; b[1] -= 2 {
        io::println(f"fill {b[0]} {b[1]}")
    }

    for var c: [Cell; len_of(2)]; c[1].v < 100; ++c[1].v {
        if c[1].v == 9 {
            break
        }
    }

    io::println(f"over {first_over(1, 8)} reads {reads}")
    return 0
}

// --- lit wiring ---
// REQUIRES: host-linux
// RUN: rm -f %t.exe
// RUN: %kairo %s %S/runtime_stack_none.c -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// RUN: rm -f %t.exe
// RUN: %kairo %s %S/runtime_stack_hook.c -O2 -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      turn 0 of 3
// CHECK-NEXT: turn 2 of 3
// CHECK-NEXT: fill 5 5
// CHECK-NEXT: fill 5 3
// CHECK-NEXT: fill 5 1
// CHECK-NEXT: gone 9
// CHECK-NEXT: gone 7
// CHECK-NEXT: gone 9
// CHECK-NEXT: over 9 reads 3
