// Struct destructuring by field name: `var {r, g} = c` binds each field the
// pattern names, in any order, and leaves the others unread. A `*x` binder
// points at the field, `const` makes a binder read-only, a written type
// converts, and a generic struct destructures the same inferred or written.

// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe

struct Color {
    var r: u8
    var g: u8
    var b: u8
}

struct <T> Pair {
    var first:  T
    var second: T
}

struct Named {
    var id:   i32
    var name: string
}

fn make_color() -> Color {
    return Color { r: 1, g: 2, b: 3 }
}

fn <T> make_pair(a: T, b: T) -> Pair<T> {
    return Pair<T> { first: a, second: b }
}

fn <T> second_of(p: Pair<T>) -> T {
    var {second} = p
    return second
}

fn all_fields() -> i32 {
    var color = Color { r: 25, g: 12, b: 3 }
    var {r, g, b} = color
    return r + g + b // 40
}

fn any_order_and_subset() -> i32 {
    var color = Color { r: 25, g: 12, b: 3 }
    var {b: i32, r: i32} = color
    return r * 100 + b // 2503
}

fn discard_binds_nothing() -> i32 {
    var color = Color { r: 25, g: 12, b: 3 }
    var {g, _} = color
    return g // 12
}

fn binders_are_copies() -> i32 {
    var color = Color { r: 25, g: 12, b: 3 }
    var {r} = color
    r = 99
    var kept: i32 = color.r
    return kept * 1000 + r // 25099
}

fn pointer_binder_writes_through() -> i32 {
    var color = Color { r: 25, g: 12, b: 3 }
    var {*g} = color
    *g = 40
    return color.g // 40
}

fn const_binder() -> i32 {
    var color = Color { r: 25, g: 12, b: 3 }
    const {r, g} = color
    return r + g // 37
}

fn written_type_converts() -> i32 {
    var color = Color { r: 200, g: 12, b: 3 }
    var {r: u32} = color
    return (r + 100) as i32 // 300
}

fn prvalue_value() -> i32 {
    var {g, b} = make_color()
    return g * 10 + b // 23
}

fn move_only_field() -> i32 {
    var n = Named { id: 7, name: "seven" }
    var {id, name} = n
    return id * 100 + name.size() as i32 // 705
}

fn generic_written() -> i32 {
    var p = Pair<i32> { first: 20, second: 22 }
    var {first, second} = p
    return first * 100 + second // 2022
}

fn generic_inferred() -> i32 {
    var s = second_of(make_pair(20, 42))
    return s // 42
}

fn main() -> i32 {
    if all_fields() != 40 { return 1 }
    if any_order_and_subset() != 2503 { return 2 }
    if discard_binds_nothing() != 12 { return 3 }
    if binders_are_copies() != 25099 { return 4 }
    if pointer_binder_writes_through() != 40 { return 5 }
    if const_binder() != 37 { return 6 }
    if written_type_converts() != 300 { return 7 }
    if prvalue_value() != 23 { return 8 }
    if move_only_field() != 705 { return 9 }
    if generic_written() != 2022 { return 10 }
    if generic_inferred() != 42 { return 11 }
    return 0
}
