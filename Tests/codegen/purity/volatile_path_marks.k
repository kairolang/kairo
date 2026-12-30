// A read of volatile memory happens each time it is written, so a function
// that makes one has no mark, wherever in the path the `volatile` is: the
// object, a field in the middle, what a pointer points at, an array.

struct Regs {
    var st: i32
    var c:  i32
}

struct Bank { var a: [i32; 4] }

struct Dev {
    var plain: Regs
    var r:     volatile Regs
    var b:     volatile Bank
}

struct Count { var n: volatile i32 }

var port: volatile Regs

fn in_the_middle(d: *Dev) -> i32 {
    return d->r.st
}

fn behind_pointer(d: *volatile Regs) -> i32 {
    return d->st
}

fn of_array(d: *Dev) -> i32 {
    return d->b.a[1]
}

fn of_tuple(p: *(volatile Regs, i32)) -> i32 {
    return p->0.st
}

fn of_global() -> i32 {
    return port.st
}

fn copies_whole(c: *Count) -> i32 {
    var e = *c
    return 1
}

fn not_volatile(d: *Dev) -> i32 {
    return d->plain.st
}

fn main() -> i32 {
    var d: Dev
    d.plain.st = 0
    return in_the_middle(&d) - in_the_middle(&d) + not_volatile(&d)
}

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo %s -finfer-purity --print-ir-no-deps 2>&1 | %FileCheck %s
// CHECK: __attribute{{(__)?}}((pure)) signed int not_volatile(
// RUN: %kairo %s -finfer-purity --print-ir-no-deps 2>&1 | %FileCheck %s --check-prefix=NEG
// NEG-NOT: (({{const|pure}})) signed int {{in_the_middle|behind_pointer|of_array|of_tuple|of_global|copies_whole}}(
// NEG: signed int main(
