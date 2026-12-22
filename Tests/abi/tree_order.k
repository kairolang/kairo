// A set in a name has one order whatever order its members came in, and a
// member that comes twice is written once. The order goes by the members' texts
// without backreferences, which no comparison writes: operands that share
// large subtrees and differ late cost no more than the way down to the
// difference.

import ABI::Mangle::{
    encode,
    measure,
    stamp,
}
import ABI::Tree::{
    Node,
    Tree,
}
import std

/// fn f() of module zoo with these qualifiers.
fn function(@inout t: Tree, const qualifiers: [Node]) -> Node {
    var signature = t.signature(0, [], qualifiers, t.basic('u'))
    return t.function('F', t.root("zoo"), "f", signature)
}

fn show(@inout t: Tree, const qualifiers: [Node]) {
    std::println(try encode(t, function(&t, qualifiers)) catch => "refused")
}

fn doubled(@inout t: Tree, leaf: char, depth: i32) -> Node {
    var n = t.basic(leaf)
    for var i: i32 = 0; i < depth; ++i {
        n = t.tuple([n, n])
    }

    return n
}

/// A chain of pairs with `shared` on the left of each and `leaf` at the end.
fn late(@inout t: Tree, shared: Node, leaf: char, depth: i32) -> Node {
    var n = t.basic(leaf)
    for var i: i32 = 0; i <= depth; ++i {
        n = t.tuple([shared, n])
    }

    return n
}

fn linear(@inout t: Tree, const members: [Node], bound: u64) {
    var w = try measure(t, function(&t, [t.qualifier('p', members)])) catch => return
    std::println(
        if (w.visits <= bound) => "linear" else => f"{w.visits} visits",
    )
}

fn main() -> i32 {
    var t:    Tree
    var zoo        = t.root("zoo")
    var res        = t.nested('t', zoo, "Res")
    var point      = t.nested('t', zoo, "Point")
    var loud       = t.nested('t', zoo, "Loud")
    var shape      = t.nested('t', zoo, "Shape")
    var p0         = t.generic(0)

    // letters
    // CHECK: {{^}}_KNFC3zoo1fEDaEcw4moveEplEuEyEEu{{$}}
    show(
        &t,
        [
            t.qualifier('y', []),
            t.qualifier('p', [t.basic('l')]),
            t.qualifier('u', []),
            t.qualifier('c', [t.named("move")]),
            t.qualifier('a', []),
        ],
    )

    // contract names go by their bytes, not by their lengths
    // CHECK-NEXT: {{^}}_KNFC3zoo1fEDcw9aapcs_vfpw4copyw6ms_abiEEu{{$}}
    show(
        &t,
        [
            t.qualifier(
                'c',
                [t.named("ms_abi"), t.named("copy"), t.named("aapcs_vfp"), t.named("copy")],
            ),
        ],
    )

    // a panic set, in two orders and with a repeat: "NtC3zoo3Res" is less than
    // "NtC3zoo5Point", which is less than "l"
    // CHECK-NEXT: {{^}}_KNFC3zoo1fEDpNtB1_3ResNtB1_5PointlEEu{{$}}
    show(&t, [t.qualifier('p', [t.basic('l'), point, res])])
    // CHECK-NEXT: {{^}}_KNFC3zoo1fEDpNtB1_3ResNtB1_5PointlEEu{{$}}
    show(&t, [t.qualifier('p', [point, res, t.basic('l'), point])])

    // conjuncts: the tree of && is flat, || keeps its order and what is under it
    var a = t.implements(p0, loud)
    var b = t.implements(p0, shape)
    var c = t.operation("lor", [b, t.operation("land", [b, a])])
    // CHECK-NEXT: {{^}}_KNFC3zoo1fEDrKXip_NtB1_4LoudKXip_NtB1_5ShapeKXo3lorip_Bv_o4landip_Bv_ip_Bg_EEEEu{{$}}
    show(&t, [t.qualifier('r', [t.computed(c), t.computed(b), t.computed(a)])])
    // CHECK-NEXT: {{^}}_KNFC3zoo1fEDrKXip_NtB1_4LoudKXip_NtB1_5ShapeKXo3lorip_Bv_o4landip_Bv_ip_Bg_EEEEu{{$}}
    show(
        &t,
        [
            t.qualifier(
                'r',
                [
                    t.computed(
                        t.operation(
                            "land",
                            [t.operation("land", [b, c]), t.operation("land", [a, b])],
                        ),
                    ),
                ],
            ),
        ],
    )

    // one conjunct, 2^60 times over
    var many = a
    for var i: i32 = 0; i < 60; ++i {
        many = t.operation("land", [many, many])
    }

    // CHECK-NEXT: {{^}}_KNFC3zoo1fEDrKXip_NtB1_4LoudEEu{{$}}
    show(&t, [t.qualifier('r', [t.computed(many)])])

    // two types that are one after their sets are ordered share one text
    var one = t.function_value(
        t.signature(0, [], [t.qualifier('p', [res, point])], t.basic('u')),
    )

    var two = t.function_value(
        t.signature(0, [], [t.qualifier('p', [point, res])], t.basic('u')),
    )

    // CHECK-NEXT: {{^}}_KDxu2_5aTFEDpNtC3zoo3ResNtBd_5PointEEuB7_EE{{$}}
    std::println(
        try encode(t, t.special("~", [t.tuple([one, two])])) catch => "refused",
    )

    // a stamp has the order too
    // CHECK-NEXT: {{^}}FEDpNtC3zoo3ResNtB5_5PointEEu{{$}}
    std::println(try stamp(t, two) catch => "refused")

    // 60 pairs deep, the difference is the last byte
    var shared = doubled(&t, 'l', 40)
    var x      = late(&t, shared, 'l', 60)
    var y      = late(&t, shared, 'm', 60)
    var z      = late(&t, shared, 'x', 60)
    // CHECK-NEXT: {{^}}_KDz47fdd83c65f3c7229ae1c70fad57b31dC0{{$}}
    show(&t, [t.qualifier('p', [x, y, z])])
    // CHECK-NEXT: {{^}}_KDz47fdd83c65f3c7229ae1c70fad57b31dC0{{$}}
    show(&t, [t.qualifier('p', [z, y, x, z])])
    // CHECK-NEXT: linear
    linear(&t, [z, y, x], 1000)
    // the difference is first and every type after it is shared
    // CHECK-NEXT: {{^}}_KDzffe5023e67011e9b9087be8032f5c2e2C0{{$}}
    show(
        &t,
        [t.qualifier('p', [t.tuple([t.basic('x'), shared]), t.tuple([t.basic('l'), shared])])],
    )

    // nothing is shared and both are 2^60 leaves
    // CHECK-NEXT: {{^}}_KDz42f03d4c0c2e1edb7e3606f0ec1bed40C0{{$}}
    show(&t, [t.qualifier('p', [doubled(&t, 'm', 60), doubled(&t, 'l', 60)])])
    // CHECK-NEXT: linear
    linear(&t, [doubled(&t, 'm', 60), doubled(&t, 'l', 60)], 600)
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -I %S/../../Compiler -o %t.exe
// RUN: %t.exe | %FileCheck %s
