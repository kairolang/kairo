// Kairo has no ',' operator, so no 'operator,' of a C++ class runs in a Kairo
// program: a value of such a class is the one the program made, wherever it is
// held on its way: '??', a call's argument, a tuple, an arm, a nullable, a
// capture, a 'try' and a list

ffi "c++" import "inputs/list.hh"

import std::io::println

fn <T impl Copyable> same(const x: T) -> T {
    return x
}


fn free_risky(c: bool) panic -> free_list::Item {
    if c {
        panic "no"
    }

    return free_list::make(7)
}

fn free_maybe(c: bool) -> free_list::Item? {
    if c {
        return free_list::make(8)
    }

    return null
}

fn free_all() {
    println(f"??: {(free_maybe(false) ?? free_list::make(9)).value()}")
    println(
        f"?? of a value: {(free_maybe(true) ?? free_list::make(9)).value()}",
    )

    println(f"generic call: {same(free_list::make(5)).value()}")
    println(f"generic call twice: {same(same(free_list::make(6))).value()}")

    var pair = (free_list::make(10), 1)
    println(f"tuple: {pair.0.value()}")
    println(f"tuple of a call: {(same(free_list::make(11)), 1).0.value()}")

    for n in 1..=2 {
        var arm = match n {
            case 1  => same(free_list::make(12))
            default => free_list::make(13)
        }

        println(f"match arm: {arm.value()}")
        println(
            f"if arm: {(if (n == 1) => (free_list::make(14)) else => same(free_list::make(15))).value()}",
        )
    }

    var some: free_list::Item? = same(free_list::make(16))
    if some != null {
        println(f"nullable: {some.value()}")
    }

    var held = free_list::make(17)
    var by   = fn () -> i32 { return same(held).value() }
    println(f"capture: {by()}")

    for c in [false, true] {
        var got = try free_risky(c) catch => free_list::make(1)
        println(f"try: {got.value()}")
        println(
            f"try in a call: {same(try free_risky(c) catch => free_list::make(2)).value()}",
        )
    }

    var items = [free_list::make(18), same(free_list::make(19))]
    println(f"list: {items[0].value() + items[1].value()}")
}

fn member_risky(c: bool) panic -> member_list::Item {
    if c {
        panic "no"
    }

    return member_list::make(7)
}

fn member_maybe(c: bool) -> member_list::Item? {
    if c {
        return member_list::make(8)
    }

    return null
}

fn member_all() {
    println(f"??: {(member_maybe(false) ?? member_list::make(9)).value()}")
    println(
        f"?? of a value: {(member_maybe(true) ?? member_list::make(9)).value()}",
    )

    println(f"generic call: {same(member_list::make(5)).value()}")
    println(f"generic call twice: {same(same(member_list::make(6))).value()}")

    var pair = (member_list::make(10), 1)
    println(f"tuple: {pair.0.value()}")
    println(f"tuple of a call: {(same(member_list::make(11)), 1).0.value()}")

    for n in 1..=2 {
        var arm = match n {
            case 1  => same(member_list::make(12))
            default => member_list::make(13)
        }

        println(f"match arm: {arm.value()}")
        println(
            f"if arm: {(if (n == 1) => (member_list::make(14)) else => same(member_list::make(15))).value()}",
        )
    }

    var some: member_list::Item? = same(member_list::make(16))
    if some != null {
        println(f"nullable: {some.value()}")
    }

    var held = member_list::make(17)
    var by   = fn () -> i32 { return same(held).value() }
    println(f"capture: {by()}")

    for c in [false, true] {
        var got = try member_risky(c) catch => member_list::make(1)
        println(f"try: {got.value()}")
        println(
            f"try in a call: {same(try member_risky(c) catch => member_list::make(2)).value()}",
        )
    }

    var items = [member_list::make(18), same(member_list::make(19))]
    println(f"list: {items[0].value() + items[1].value()}")
}

fn main() -> i32 {
    free_all()
    println(f"free ran {take_list_runs()}")
    member_all()
    println(f"member ran {take_list_runs()}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.o2.exe
// RUN: %kairo %s -O0 -o %t.exe --cache-dir %t.d/o0
// RUN: %t.exe | %FileCheck %s
// RUN: %kairo %s -O2 -o %t.o2.exe --cache-dir %t.d/o2
// RUN: %t.o2.exe | %FileCheck %s
// CHECK:      ??: 9
// CHECK-NEXT: ?? of a value: 8
// CHECK-NEXT: generic call: 5
// CHECK-NEXT: generic call twice: 6
// CHECK-NEXT: tuple: 10
// CHECK-NEXT: tuple of a call: 11
// CHECK-NEXT: match arm: 12
// CHECK-NEXT: if arm: 14
// CHECK-NEXT: match arm: 13
// CHECK-NEXT: if arm: 15
// CHECK-NEXT: nullable: 16
// CHECK-NEXT: capture: 17
// CHECK-NEXT: try: 7
// CHECK-NEXT: try in a call: 7
// CHECK-NEXT: try: 1
// CHECK-NEXT: try in a call: 2
// CHECK-NEXT: list: 37
// CHECK-NEXT: free ran 0
// CHECK-NEXT: ??: 9
// CHECK-NEXT: ?? of a value: 8
// CHECK-NEXT: generic call: 5
// CHECK-NEXT: generic call twice: 6
// CHECK-NEXT: tuple: 10
// CHECK-NEXT: tuple of a call: 11
// CHECK-NEXT: match arm: 12
// CHECK-NEXT: if arm: 14
// CHECK-NEXT: match arm: 13
// CHECK-NEXT: if arm: 15
// CHECK-NEXT: nullable: 16
// CHECK-NEXT: capture: 17
// CHECK-NEXT: try: 7
// CHECK-NEXT: try in a call: 7
// CHECK-NEXT: try: 1
// CHECK-NEXT: try in a call: 2
// CHECK-NEXT: list: 37
// CHECK-NEXT: member ran 0
