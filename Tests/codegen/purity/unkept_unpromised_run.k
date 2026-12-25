// A function that promises nothing may do everything that is an error in one
// that wrote `const` or `@pure`. It has no mark, nor has a function that calls
// it from another file, so each call is made as it is written.

import self::inputs::unkept::construct
import self::inputs::unkept::cxx_default
import self::inputs::unkept::field_default
import self::inputs::unkept::given_read
import self::inputs::unkept::given_write
import self::inputs::unkept::operand_copy
import self::inputs::unkept::owning_assignment
import self::inputs::unkept::place_copy
import self::inputs::unkept::specialization
import self::inputs::unkept::static_local
import self::inputs::unkept::thread_use
import self::inputs::unkept::volatile_part
import std::io::println

@no_inline
fn builds() -> i32 {
    return construct::plain()
}

@no_inline
fn takes_a_cxx_default() -> i32 {
    return cxx_default::plain()
}

@no_inline
fn takes_a_field_default() -> i32 {
    return field_default::plain()
}

@no_inline
fn reads_given(x: i32) -> i32 {
    return given_read::plain(x)
}

@no_inline
fn writes_given(c: given_write::Cells) -> i32 {
    return given_write::plain(c)
}

@no_inline
fn copies_operands(const a: operand_copy::Item) -> i32 {
    return operand_copy::plain(a, a)
}

@no_inline
fn copies_a_place(p: *place_copy::Item) -> i32 {
    return place_copy::plain(p)
}

@no_inline
fn calls_a_specialization() -> i32 {
    return specialization::plain()
}

@no_inline
fn keeps_a_static() -> i32 {
    return static_local::plain()
}

@no_inline
fn uses_a_thread() -> i32 {
    return thread_use::plain()
}

@no_inline
fn reads_volatile(d: *volatile_part::Dev) -> i32 {
    return volatile_part::plain(d)
}

fn main() -> i32 {
    construct::plain()
    construct::plain()
    builds()
    println(f"construct {construct::count()}")

    cxx_default::plain()
    cxx_default::plain()
    takes_a_cxx_default()
    println(f"cxx_default {cxx_default::count()}")

    field_default::plain()
    field_default::plain()
    takes_a_field_default()
    println(f"field_default {field_default::count()}")

    println(f"given_read {given_read::plain(1)} {reads_given(1)}")
    given_read::set(9)
    println(f"given_read {given_read::plain(1)} {reads_given(1)}")

    var n = 0
    var c = given_write::Cells { p: &n }
    given_write::plain(c)
    given_write::plain(c)
    writes_given(c)
    println(f"given_write {n}")

    var o = operand_copy::Item(5)
    operand_copy::plain(o, o)
    operand_copy::plain(o, o)
    copies_operands(o)
    println(f"operand_copy {operand_copy::count()}")

    var a = owning_assignment::Item(5)
    owning_assignment::plain(owning_assignment::Item(1), a)
    owning_assignment::plain(owning_assignment::Item(1), a)
    println(f"owning_assignment {owning_assignment::count()}")

    var p = place_copy::Item(5)
    place_copy::plain(&p)
    place_copy::plain(&p)
    copies_a_place(&p)
    println(f"place_copy {place_copy::count()}")

    specialization::plain()
    specialization::plain()
    calls_a_specialization()
    println(f"specialization {specialization::count()}")

    static_local::plain()
    static_local::raise()
    println(f"static_local {static_local::plain()} {keeps_a_static()}")

    thread_use::plain()
    uses_a_thread()
    println(f"thread_use {thread_use::count()}")

    var d = volatile_part::Dev { regs: volatile_part::Regs { st: 5 } }
    println(f"volatile_part {volatile_part::plain(&d)} {reads_volatile(&d)}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: %kairo %s -finfer-purity --print-ir 2>&1 | %FileCheck %s --check-prefix=MARKS --implicit-check-not="error [" --implicit-check-not="{{const|pure}})) signed int {{([a-z_]+::)*(plain|builds|takes_a_cxx_default|takes_a_field_default|reads_given|writes_given|copies_operands|copies_a_place|calls_a_specialization|keeps_a_static|uses_a_thread|reads_volatile)}}("
// MARKS: ((pure)) signed int {{([a-z_]+::)*}}kept(
// MARKS: signed int main(
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.o2.exe
// RUN: %kairo %s -finfer-purity -O0 -o %t.exe --cache-dir %t.d/o0
// RUN: %t.exe | %FileCheck %s
// RUN: %kairo %s -finfer-purity -O2 -o %t.o2.exe --cache-dir %t.d/o2
// RUN: %t.o2.exe | %FileCheck %s
// CHECK:      construct 3
// CHECK-NEXT: cxx_default 3
// CHECK-NEXT: field_default 3
// CHECK-NEXT: given_read 2 2
// CHECK-NEXT: given_read 9 9
// CHECK-NEXT: given_write 3
// CHECK-NEXT: operand_copy 6
// CHECK-NEXT: owning_assignment 2
// CHECK-NEXT: place_copy 3
// CHECK-NEXT: specialization 3
// CHECK-NEXT: static_local 1 1
// CHECK-NEXT: thread_use 1
// CHECK-NEXT: volatile_part 5 5
