// An ADT whose payload reaches the enum itself through a vector, a map or
// a generic record's argument holds it by pointer, not by value: no layout
// cycle, so it compiles and runs. Laying out the niche-shaped one
// (`Loop { body: [Op] }`, one payload field) asks for the layout of every
// ADT the field's type names, and that walk meets `Op` again before `Op`'s
// own layout is done.

enum Op {
    Inc,
    Loop { body: [Op] },
}

// A dataless variant and one with a payload field reaching the enum through
// a map's value.
enum Tree {
    Leaf,
    Node { kids: {i32: Tree} },
}

// Each reaches the other through a vector.
enum Ma { X, Y { b: [Mb] } }
enum Mb { P, Q { a: [Ma] } }

// A generic ADT whose field names a concrete instance of itself.
enum <T> G { X, Y { v: [G<i32>] } }

// A by-value field on one side and a pointer record on the other, in both
// declaration orders: the walk enters the cycle from either end.
struct <T> Ref { var p: *T? }
enum A1 { X, Y { b: Ref<B1> } }
enum B1 { P, Q { a: A1 } }
enum B2 { P, Q { a: A2 } }
enum A2 { X, Y { b: Ref<B2> } }

fn count(const ops: [Op]) -> i32 {
    var n = 0
    for var i: usize = 0; i < ops.size(); ++i {
        n += match ops[i] {
            case .Inc            => 1
            case .Loop(var body) => 10 * count(body)
        }
    }

    return n
}

fn mcount(const b: [Mb]) -> i32 {
    var n = 0
    for var i: usize = 0; i < b.size(); ++i {
        n += match b[i] {
            case .P => 1
            case .Q => 2
        }
    }

    return n
}

fn main() -> i32 {
    var inner: [Op] = [Op::Inc, Op::Inc]
    var ops:   [Op] = [Op::Inc, Op::Loop { body: inner }]
    if count(ops) != 21 {
        return 1
    }

    var t = Tree::Leaf
    var tl = match t {
        case .Leaf => 1
        case .Node => 2
    }

    if tl != 1 {
        return 2
    }

    var bs: [Mb] = [Mb::P, Mb::Q { a: [Ma::X] }]
    var m        = Ma::Y { b: bs }
    var mn = match m {
        case .X        => 0
        case .Y(var b) => mcount(b)
    }

    if mn != 3 {
        return 3
    }

    var g: G<u8> = G<u8>::Y { v: [G<i32>::X] }
    var gn = match g {
        case .X        => 0
        case .Y(var v) => v.size() as i32
    }

    if gn != 1 {
        return 4
    }

    var b1 = B1::Q { a: A1::X }
    var b2 = B2::Q { a: A2::X }
    var bn = match b1 {
        case .P => 0
        case .Q => 1
    }

    bn += match b2 {
        case .P => 0
        case .Q => 1
    }

    if bn != 2 {
        return 5
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// The type-check alone must exit 0 with nothing printed.
// RUN: %kairo %s --type-check-only 2>&1 | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe
