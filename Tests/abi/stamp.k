// The attribute that carries a stamp, spelled as clang reads it, and the macro
// a header writes in its place. The printed file holds every kind of
// declaration that takes one, and clang accepts it with no warning. A text that
// cannot stand in a string literal stops the program.

import ABI::Mangle::stamp
import ABI::Stamp::{
    stamp_attribute,
    stamp_macro,
    stamp_macro_definition,
}
import ABI::Tree::{
    Node,
    Tree,
}
import std
import sys::args
import sys::os_str

fn text_of(const t: Tree, n: Node) -> string {
    return try stamp(t, n) catch => "refused"
}

fn line(const before: string, const attribute: string, const after: string) {
    std::print(before)
    std::print(attribute)
    std::println(after)
}

/// One declaration of each kind, `a` to `d` are the four stamps.
fn source(const a: string, const b: string, const c: string, const d: string) {
    std::print(stamp_macro_definition())
    line("namespace ", stamp_attribute(a), " zoo {}")
    line("template <class T> struct ", stamp_attribute(b), " Box {")
    line("    ", stamp_attribute(c), " Box() {}")
    line("    ", stamp_attribute(c), " void get() {}")
    std::println("};")
    line(
        "template <class T> ",
        stamp_attribute(c),
        " T ident(T v) { return v; }",
    )

    line("", stamp_attribute(d), " int variable = 0;")
    line("auto closure = []() ", stamp_attribute(c), " {};")
    line("struct ", stamp_macro(d), " Point {};")
    std::println("void use() { Box<int>().get(); ident(variable); closure(); }")
}

fn refused(which: i32) {
    match which {
        // CHECK-REFUSED: internal error: symbol tree: stamp_attribute: an empty stamp
        case 0  { std::println(stamp_attribute("")) }
        // CHECK-REFUSED: internal error: symbol tree: stamp_attribute: byte 34 at offset 1 of a stamp
        case 1  { std::println(stamp_attribute("C\"")) }
        // CHECK-REFUSED: internal error: symbol tree: stamp_attribute: byte 92 at offset 0 of a stamp
        case 2  { std::println(stamp_attribute("\\")) }
        // CHECK-REFUSED: internal error: symbol tree: stamp_attribute: byte 46 at offset 1 of a stamp
        case 3  { std::println(stamp_macro("C.")) }
        // CHECK-REFUSED: internal error: symbol tree: stamp_attribute: byte 195 at offset 0 of a stamp
        case 4  { std::println(stamp_macro("é")) }
        default { }
    }

    std::println(f"case {which} was accepted")
}

fn main() -> i32 {
    var given? = args::get(1)
    if given != null {
        refused((os_str::to_string(given) ?? "").parse<i32>() ?? -1)
        return 0
    }

    var t:       Tree
    var zoo           = t.root("zoo")
    var box           = t.nested('t', zoo, "Box")
    var holed         = t.instance(box, [t.hole(0, .Arguments)])
    var point         = t.nested('t', zoo, "Point")
    var nullable      = t.unary('Q', t.hole(0, .Operands))

    // no hole, a hole in an instance, a hole after a type tag
    // CHECK: #define KAIRO_STAMP(stamp) __attribute__((external_source_symbol(language="Kairo", defined_in=stamp, generated_declaration)))
    // CHECK: namespace __attribute__((external_source_symbol(language="Kairo", defined_in="C3zoo", generated_declaration))) zoo {}
    // CHECK: struct __attribute__((external_source_symbol(language="Kairo", defined_in="INtC3zoo3BoxZ_E", generated_declaration))) Box {
    // CHECK: defined_in="QZ_"
    // CHECK: int variable = 0;
    // CHECK: struct KAIRO_STAMP("NtC3zoo5Point") Point {};
    source(
        text_of(t, zoo),
        text_of(t, holed),
        text_of(t, nullable),
        text_of(t, point),
    )

    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, kcc
// RUN: rm -f %t.exe %t.cpp
// RUN: %kairo %s -I %S/../../Compiler -o %t.exe
// RUN: %t.exe > %t.cpp
// RUN: %FileCheck %s < %t.cpp
// RUN: %kcc -x c++ -std=c++20 -fsyntax-only -Werror %t.cpp
// RUN: for i in $(seq 0 4); do not --crash %t.exe $i || exit 1; done 2>&1 | %FileCheck --check-prefix=CHECK-REFUSED --implicit-check-not=accepted %s
