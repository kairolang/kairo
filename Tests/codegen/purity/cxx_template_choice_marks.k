// A copy of a C++ class keeps the mark its function earns when C++ overload
// resolution picks the trivial copy, though the class has a constructor
// template. A conversion of a C++ enum runs no operator, and an explicit
// specialization's own attribute counts. A copy or an operator that a template
// may take leaves no mark.

ffi "c++" import "inputs/template_choice.hh"

fn picky(x: i32) -> i32 {
    var a: Picky
    var b        = a
    return x
}

fn number(x: Flag) -> i32 {
    return x as u32 as i32
}

fn kept(const s: *Slot<i32>) -> i32 {
    return s->kept()
}

fn copies(x: i32) -> i32 {
    var a: Taker
    var b        = a
    return x
}

fn assigns(x: i32) -> i32 {
    var a: Setter
    var b: Setter
    a = b
    return x
}

fn joins(x: Flag) -> i32 {
    return x | Flag::fb
}

fn compares(x: Flag) -> bool {
    return x == Flag::fb
}

fn gets(const s: *Slot<i32>) -> i32 {
    return s->get()
}

fn main() -> i32 {
    var s: Slot<i32>
    picky(1)
    number(Flag::fa)
    kept(&s)
    copies(1)
    assigns(1)
    joins(Flag::fa)
    compares(Flag::fa)
    gets(&s)
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s -finfer-purity --print-ir-no-deps 2>&1 || true; } | %FileCheck %s
// CHECK-DAG: __attribute{{(__)?}}((const)) signed int picky(
// CHECK-DAG: __attribute{{(__)?}}((const)) signed int number(
// CHECK-DAG: __attribute{{(__)?}}((pure)) signed int kept(
// RUN: { %kairo %s -finfer-purity --print-ir-no-deps 2>&1 || true; } | %FileCheck %s --check-prefix=NEG
// NEG-NOT: (({{const|pure}})) {{signed int|bool}} {{copies|assigns|joins|compares|gets}}(
// NEG: signed int main(
