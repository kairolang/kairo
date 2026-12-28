// A record written out of field order, with fields that cannot be moved, that
// is only lent to a call: no variable of the file is built that way. Its
// fields are made in the order written, and end after the call.
import std::io::println

var steps: i32 = 0

class Part {
    pub var id: i32 = 0

    fn Part(self) { }

    fn Part(self, id: i32) {
        self.id = id
        steps   = steps * 10 + id
    }

    @copy fn Part(self, const other: Self) = delete
    @move fn Part(self, other: Self) = delete

    fn op finally(self) {
        steps = steps * 10 + self.id + 4
    }
}

struct Pair {
    var p: Part
    var q: Part
}

fn sum(const t: Pair) -> i32 {
    steps = steps * 10
    return t.p.id * 10 + t.q.id
}

pub fn <T> lend(x: T) -> i32 {
    return sum(Pair { q: Part(1), p: Part(2) }) + (sizeof(T) as i32)
}

fn main() -> i32 {
    var plain = sum(Pair { q: Part(1), p: Part(2) })
    println(f"{plain} {steps}")
    steps = 0
    var generic = lend(plain)
    println(f"{generic} {steps}")
    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -O0 -o %t.exe --cache-dir %t.d/c
// RUN: %t.exe | %FileCheck %s
// CHECK:      21 12056
// CHECK-NEXT: 25 12056

// The header of the generic declares the storage its body uses.
// RUN: %kairo %s --type-check-only --emit-headers %t.d/h
// RUN: %FileCheck %s --check-prefix=HH < %t.d/h/init_field_raw_order_lent_only_run.hh
// HH: union __kairo_ur {
// HH: ::__kairo_ur<{{.*}}Pair> __k_rt0;
