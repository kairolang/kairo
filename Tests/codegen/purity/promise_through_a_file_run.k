// A promised function may call an unpromised one of another file whose body it
// could hold itself: a body keeps the promise or breaks it, wherever it is
// written.

ffi "c++" import "inputs/same_verdict/pack.hh"

import self::inputs::same_verdict::bodies
import std::io::println

@pure
@no_inline
fn here_receiver(const s: string) -> usize {
    return s.length()
}

@pure
@no_inline
fn there_receiver(const s: string) -> usize {
    return bodies::receiver(s)
}

@pure
@no_inline
fn here_operand(const s: string) -> usize {
    return s % 4
}

@pure
@no_inline
fn there_operand(const s: string) -> usize {
    return bodies::operand(s)
}

@pure
@no_inline
fn here_pack(n: i32) -> i32 {
    return first_of(n, 2)
}

@pure
@no_inline
fn there_pack(n: i32) -> i32 {
    return bodies::pack(n)
}

@no_inline
fn here_generic_default() const -> i32 {
    var b: bodies::Box<i32>
    return b.value
}

@no_inline
fn there_generic_default() const -> i32 {
    return bodies::generic_default()
}

@no_inline
fn here_sibling_default() const -> i32 {
    var n: bodies::Next
    return n.second
}

@no_inline
fn there_sibling_default() const -> i32 {
    return bodies::sibling_default()
}

@pure
@no_inline
fn here_static_default() -> i32 {
    static l: bodies::Limits
    return l.steps[1] + l.code
}

@pure
@no_inline
fn there_static_default() -> i32 {
    return bodies::static_default()
}

@pure
@no_inline
fn here_static_variant() -> bool {
    static c: bodies::Color = bodies::Color::Green
    return c == bodies::Color::Green
}

@pure
@no_inline
fn there_static_variant() -> bool {
    return bodies::static_variant()
}

@pure
@no_inline
fn here_static_constants() -> i32 {
    static at:     *i32 = &bodies::grid[1]
    static narrow: bool = !bodies::WIDE
    static step:   i32  = if bodies::WIDE => 4 else if !bodies::WIDE => 5 else => 6
    static code:   i32  = bodies::Color::Green as i32
    static none:   i32  = (!bodies::WIDE) as i32
    static back:   i32  = -(if bodies::WIDE => 3 else => 2)
    return if narrow => 0 else => *at + step + code + none + back
}

@pure
@no_inline
fn there_static_constants() -> i32 {
    return bodies::static_constants()
}

@pure
@no_inline
fn here_nullable_default() -> i32 {
    var m: bodies::Maybe
    return if m.absent => 0 else => m.given
}

@pure
@no_inline
fn there_nullable_default() -> i32 {
    return bodies::nullable_default()
}

@pure
@no_inline
fn here_cast_default() -> bool {
    var c: bodies::Chosen
    return c.level == bodies::Level::High
}

@pure
@no_inline
fn there_cast_default() -> bool {
    return bodies::cast_default()
}

@pure
@no_inline
fn here_variant_default() -> i32 {
    var d: bodies::Drawn
    return d.sides
}

@pure
@no_inline
fn there_variant_default() -> i32 {
    return bodies::variant_default()
}

@pure
@no_inline
fn there_variant_body() -> i32 {
    return bodies::variant_body()
}

@pure
@no_inline
fn here_match_default() -> i32 {
    var p: bodies::Picked
    return p.size + p.radius
}

@pure
@no_inline
fn there_match_default() -> i32 {
    return bodies::match_default()
}

@pure
@no_inline
fn here_static_address() -> bool {
    static at: usize = unsafe (&bodies::grid as usize)
    return at != 0
}

@pure
@no_inline
fn there_static_address() -> bool {
    return bodies::static_address()
}

@pure
@no_inline
fn here_thread_default() -> f32 {
    return bodies::limits.ratio
}

@pure
@no_inline
fn there_thread_default() -> f32 {
    return bodies::thread_default()
}

fn main() -> i32 {
    var text: string = "seven c"
    println(f"receiver {here_receiver(text)} {there_receiver(text)}")
    println(f"operand {here_operand(text)} {there_operand(text)}")
    println(f"pack {here_pack(5)} {there_pack(5)}")
    println(
        f"generic_default {here_generic_default()} {there_generic_default()}",
    )

    println(
        f"sibling_default {here_sibling_default()} {there_sibling_default()}",
    )

    println(f"static_default {here_static_default()} {there_static_default()}")
    println(f"static_variant {here_static_variant()} {there_static_variant()}")
    println(
        f"static_constants {here_static_constants()} {there_static_constants()}",
    )

    println(
        f"nullable_default {here_nullable_default()} {there_nullable_default()}",
    )

    println(f"cast_default {here_cast_default()} {there_cast_default()}")
    println(
        f"variant_default {here_variant_default()} {there_variant_default()}",
    )

    println(f"variant_body {there_variant_body()}")
    println(f"match_default {here_match_default()} {there_match_default()}")
    println(f"static_address {here_static_address()} {there_static_address()}")

    println(f"thread_default {here_thread_default()} {there_thread_default()}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe %t.o2.exe
// RUN: %kairo %s -finfer-purity -O0 -o %t.exe --cache-dir %t.d/o0
// RUN: %t.exe | %FileCheck %s
// RUN: %kairo %s -finfer-purity -O2 -o %t.o2.exe --cache-dir %t.d/o2
// RUN: %t.o2.exe | %FileCheck %s
// CHECK:      receiver 7 7
// CHECK-NEXT: operand 3 3
// CHECK-NEXT: pack 5 5
// CHECK-NEXT: generic_default 2 2
// CHECK-NEXT: sibling_default 3 3
// CHECK-NEXT: static_default 4 4
// CHECK-NEXT: static_variant true true
// CHECK-NEXT: static_constants 8 8
// CHECK-NEXT: nullable_default 4 4
// CHECK-NEXT: cast_default true true
// CHECK-NEXT: variant_default 5 5
// CHECK-NEXT: variant_body 2
// CHECK-NEXT: match_default 5 5
// CHECK-NEXT: static_address true true
// CHECK-NEXT: thread_default 1.5 1.5
