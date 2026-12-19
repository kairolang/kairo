// `[[x, y]; n]` with a run-time count builds every element where it stays:
// one construction and one destruction each, last built first destroyed, one
// and two levels deep, for a type that can be neither copied nor moved.

import std::io

var made:  i32 = 0
var drops: i32 = 0

@no_inline
fn len_of(x: usize) -> usize {
    return x
}

class Noisy {
    var id: i32
    fn Noisy(self, id: i32) {
        made += 1
        self.id = id * 10 + made
    }

    @copy fn Noisy(self, other: Self) = delete
    fn op finally(self) {
        drops += 1
        io::print(f"~{self.id} ")
    }
}

fn pairs(n: usize) {
    var a = [[Noisy(1), Noisy(2)]; n]
    io::println(f"{a[0][0].id} {a[n - 1][1].id} made {made} drops {drops}")
}

fn deep(n: usize) {
    var a = [[[Noisy(1), Noisy(2)], [Noisy(3), Noisy(4)]]; n]
    io::println(
        f"{a[0][1][0].id} {a[n - 1][1][1].id} made {made} drops {drops}",
    )
}

fn repeated(n: usize) {
    var a = [[Noisy(5); 2]; n]
    io::println(f"{a[n - 1][0].id} made {made} drops {drops}")
}

struct Unit { }

fn plain(n: usize) {
    var a = [[1, 2]; n]
    a[1][0] = 7
    var b = [[[1, 2], [3, 4]]; n]
    var u = [[Unit{}, Unit{}]; n]
    io::println(
        f"{a[0][0]} {a[1][0]} {a[2][1]} {b[0][0][1]} {b[2][1][0]} {u.size()}",
    )
}

fn main() -> i32 {
    plain(len_of(3))
    pairs(len_of(3))
    io::println(f"drops {drops}")
    made  = 0
    drops = 0
    deep(len_of(2))
    io::println(f"drops {drops}")
    made  = 0
    drops = 0
    repeated(len_of(2))
    io::println(f"drops {drops}")
    made  = 0
    drops = 0
    pairs(len_of(1))
    io::println(f"drops {drops}")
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
// CHECK:      1 7 2 2 3 3
// CHECK-NEXT: 11 26 made 6 drops 0
// CHECK-NEXT: ~26 ~15 ~24 ~13 ~22 ~11 drops 6
// CHECK-NEXT: 33 48 made 8 drops 0
// CHECK-NEXT: ~48 ~37 ~26 ~15 ~44 ~33 ~22 ~11 drops 8
// CHECK-NEXT: 53 made 4 drops 0
// CHECK-NEXT: ~54 ~53 ~52 ~51 drops 4
// CHECK-NEXT: 11 22 made 2 drops 0
// CHECK-NEXT: ~22 ~11 drops 2
