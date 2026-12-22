// Trees read from a data file, encoded, and compared with the text the file
// states, the steps and the depth of a reader included. tree_names.txt has one
// tree for each form of declaration, then the stamps with holes;
// tree_sample.txt has random trees, long names and hashed ones among them. All
// trees of a file are nodes of one `Tree`.
//
// A line is a node, its id its place in the file:
//     builder|operand ids|letter|number|text
// or a text, for the node `id`: `name` is the symbol, `stamp` the stamp and
// `both` the stamp, which the symbol has after "_K":
//     =kind|id|steps|depth|text

import ABI::Mangle::{
    encode,
    measure,
    stamp,
}
import ABI::Tree::{
    HoleKind,
    Node,
    Tree,
}
import std
import sys::handle

fn input() -> string {
    var out:   [u8]
    var chunk: [u8; 4096]
    while true {
        var n = try handle::read(handle::stdin(), &chunk) catch => 0
        if n == 0 {
            break
        }

        for var i: usize = 0; i < n; ++i {
            out.push(chunk[i])
        }
    }

    return string::from_bytes_unchecked(unwrap!(out.c_ptr()), out.size())
}

fn split(const text: string, at: char) -> [string] {
    var out:   [string]
    var start: usize    = 0
    for var i: usize = 0; i < text.size(); ++i {
        if text.data()[i] == at as u8 {
            out.push(text[start..i].copy())
            start = i + 1
        }
    }

    out.push(text[start..].copy())
    return out
}

fn number(const text: string) -> i64 {
    return if (text.is_empty()) => (0) else => text.parse<i64>() ?? -1
}

/// The nodes of `xs` from `start` up to `end`.
fn part(const xs: [Node], start: usize, end: usize) -> [Node] {
    var out: [Node]
    for var i = start; i < end; ++i {
        out.push(xs[i])
    }

    return out
}

fn build(@inout t: Tree, const nodes: [Node], const f: [string]) -> Node {
    var x: [Node]
    if !f[1].is_empty() {
        for id in split(f[1], ' ') {
            x.push(nodes[number(id) as usize])
        }
    }

    var count      = x.size()
    var c:    char = if (f[2].is_empty()) => 0 else => f[2][0]
    var n          = number(f[3])
    var text       = f[4].copy()
    match f[0] {
        case "root"        { return t.root(text, n as u64) }
        case "nested" {
            if count == 2 {
                return t.function(c, x[0], text, x[1], text_u64(f[3]))
            }

            return t.nested(c, x[0], text, text_u64(f[3]))
        } case "extension" {
            return t.extension(x[0], x[1], part(x, 2, count))
        } case "impl_extension" {
            return t.impl_extension(x[0], x[1], x[2], part(x, 3, count))
        }
        case "conformance" { return t.conformance(x[0], x[1]) }
        case "instance"    { return t.instance(x[0], part(x, 1, count)) }
        case "basic"       { return t.basic(c) }
        case "named"       { return t.named(text) }
        case "generic"     { return t.generic(n as u64) }
        case "unary"       { return t.unary(c, x[0]) }
        case "array" {
            return if (count == 1) => t.array_of(x[0]) else => t.array(x[0], x[1])
        } case "map" {
            return if (count == 1) => t.map_of(x[0]) else => t.map(x[0], x[1])
        }
        case "parametric"  { return t.parametric(text, x) }
        case "tuple"       { return t.tuple(x) }
        case "function" {
            return if (c == 'F') => t.function_value(x[0]) else => t.function_pointer(x[0])
        }
        case "foreign"     { return t.foreign(text) }
        case "scalar"      { return t.scalar(x[0], text, n != 0) }
        case "aggregate"   { return t.aggregate(x[0], part(x, 1, count)) }
        case "computed"    { return t.computed(x[0]) }
        case "pack"        { return t.pack(x) }
        case "call"        { return t.call(x[0], part(x, 1, count)) }
        case "operation"   { return t.operation(text, x) }
        case "cast"        { return t.cast(x[0], x[1]) }
        case "query"       { return t.query(text, x[0]) }
        case "field"       { return t.field(x[0], text) }
        case "implements"  { return t.implements(x[0], x[1]) }
        case "derives"     { return t.derives_from(x[0], x[1]) }
        case "signature" {
            var end = 1 + n as usize
            return t.signature(c, part(x, 1, end), part(x, end, count), x[0])
        }
        case "parameter"   { return t.parameter(x[0], c, n != 0) }
        case "qualifier"   { return t.qualifier(c, x) }
        case "of_type"     { return t.of_type(c, x[0]) }
        case "of_path"     { return t.of_path(c, x[0]) }
        case "construction" {
            return t.construction_table(x[0], x[1], n as u64)
        }
        case "temporary"   { return t.temporary(n as u64, x[0]) }
        case "adjustment" {
            return if (c == 'v') => t.adjustment(n, number(text)) else => t.adjustment(n)
        } case "thunk" {
            return if (count == 2) => t.thunk(x[0], x[1])
                   else => t.covariant_thunk(x[0], x[1], x[2])
        }
        case "hashed"      { return t.hashed(text, x[0]) }
        case "special"     { return t.special(text, x) }
        case "hole" {
            return t.hole(n as u64, (number(text) as u8) as HoleKind)
        } default {
            std::println(f"no builder {f[0]}")
            return nodes[0]
        }
    }
}

fn text_u64(const text: string) -> u64 {
    return if (text.is_empty()) => (0) else => text.parse<u64>() ?? 0
}

fn main() -> i32 {
    var t:      Tree
    var nodes:  [Node]
    var names:  i32    = 0
    var stamps: i32    = 0
    var wrong:  i32    = 0
    for line in split(input(), '\n') {
        if line.is_empty() {
            continue
        }

        var f = split(line, '|')
        while f.size() < 5 {
            f.push("")
        }

        if line.data()[0] != '=' as u8 {
            nodes.push(build(&t, nodes, f))
            continue
        }

        var top = nodes[number(f[1]) as usize]
        if f[0] != "=stamp" {
            var want = if (f[0] == "=both") => ("_K" + f[4]) else => f[4].copy()
            var name  = try encode(t, top) catch => "refused"
            var steps = try measure(t, top).steps catch => 0
            var depth = try measure(t, top).depth catch => 0
            names += 1
            if name != want || steps != text_u64(f[2]) || depth != text_u64(f[3]) {
                wrong += 1
                std::println(
                    f"want {f[2]} {f[3]} {want}\n got {steps} {depth} {name}",
                )
            }
        }

        if f[0] != "=name" {
            var text = try stamp(t, top) catch => "refused"
            stamps += 1
            if text != f[4] {
                wrong += 1
                std::println(f"want {f[4]}\n got {text}")
            }
        }
    }

    std::println(f"{names} names, {stamps} stamps, {wrong} wrong")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -I %S/../../Compiler -o %t.exe
// RUN: %t.exe < %S/inputs/tree_names.txt | %FileCheck %s
// RUN: %t.exe < %S/inputs/tree_sample.txt | %FileCheck --check-prefix=SAMPLE %s
// CHECK: {{^}}166 names, 168 stamps, 0 wrong{{$}}
// SAMPLE: {{^}}702 names, 537 stamps, 0 wrong{{$}}
