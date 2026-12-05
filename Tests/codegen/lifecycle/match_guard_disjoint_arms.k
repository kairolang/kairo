// A `where` guard that moves a value runs only when its case's pattern
// matched. A failed guard falls through to the later cases whose pattern can
// match the same value, so only those see the value moved-from. A later case
// with a different constant, a different enum variant or a range that does
// not meet the guarded one is never reached from the guard and may use the
// value. Each function compiles clean and runs with every object released.

import std::io::println

var made:     i32 = 0
var released: i32 = 0
var fails:    i32 = 0

class R {
    var id: i32 = 0
    fn R(self, id: i32) { self.id = id; made += 1 }
    @move fn R(self, other: Self) { self.id = other.id; other.id = 0 }
    fn op finally(self) {
        if self.id != 0 {
            released += 1
            self.id = 0
        }
    }
}

enum Shape { Circle, Square }

fn chk(name: string) {
    if made != released {
        println(f"FAIL {name}: made {made} released {released}")
        fails += 1
    }
    made = 0
    released = 0
}

fn take(r: R) { println(f"took {r.id}") }
fn yes(r: R) -> bool { println(f"yes {r.id}"); return true }
fn no(r: R) -> bool { println(f"no {r.id}"); return false }

fn guard_chain(k: i32) {
    var a = R(15)
    var b = R(16)
    match k {
        case 0 where yes(a) { println("0a") }
        case 0 where yes(b) { println("0b") }
        case 1 { take(a) }
        default { }
    }
}

fn guard_rebuild(k: i32) {
    var a = R(19)
    match k {
        case 0 where yes(a) { println("g0"); a = R(20) }
        case 1 { take(a); a = R(21) }
        default { a = R(22); take(a); a = R(23) }
    }
}

fn variant_arm(s: Shape) {
    var a = R(30)
    match s {
        case .Circle where no(a) { println("circle") }
        case .Square { take(a) }
        default { println("other") }
    }
}

fn range_arm(k: i32) {
    var a = R(40)
    match k {
        case 0..=4 where no(a) { println("low") }
        case 5..10 { take(a) }
        default { println("high") }
    }
}

fn main() -> i32 {
    guard_chain(0)
    chk("guard_chain 0")
    guard_chain(1)
    chk("guard_chain 1")
    guard_rebuild(0)
    chk("guard_rebuild 0")
    guard_rebuild(1)
    chk("guard_rebuild 1")
    guard_rebuild(2)
    chk("guard_rebuild 2")
    variant_arm(Shape::Circle)
    chk("variant_arm circle")
    variant_arm(Shape::Square)
    chk("variant_arm square")
    range_arm(2)
    chk("range_arm 2")
    range_arm(7)
    chk("range_arm 7")
    println(f"fails {fails}")
    return fails
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --input-file=%t.out
// OUT:      yes 15
// OUT-NEXT: 0a
// OUT-NEXT: took 15
// OUT-NEXT: yes 19
// OUT-NEXT: g0
// OUT-NEXT: took 19
// OUT-NEXT: took 22
// OUT-NEXT: no 30
// OUT-NEXT: other
// OUT-NEXT: took 30
// OUT-NEXT: no 40
// OUT-NEXT: high
// OUT-NEXT: took 40
// OUT-NEXT: fails 0
// OUT-NOT:  FAIL
