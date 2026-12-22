// The three limits of a name, each at its number and one past it, the hashed
// form and its hint, and tuples doubled so often that only an encoder that
// enters a subtree once can finish them.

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

fn show(const t: Tree, n: Node) {
    var w    = try measure(t, n) catch => return
    var name = try encode(t, n) catch => "refused"
    if name.size() > 160 {
        name = f"{name[..16]}...{name.size()}"
    }

    std::println(f"{w.text.size()} {w.steps} {w.depth} {name}")
}

fn repeated(n: Node, count: usize) -> [Node] {
    return [Node]::filled(count, n)
}

/// fn name(types) of `parent`, with no result.
fn function(@inout t: Tree, parent: Node, const name: string, const types: [Node]) -> Node {
    var parameters: [Node]
    for type_ in types {
        parameters.push(t.parameter(type_))
    }

    return t.function(
        'F',
        parent,
        name,
        t.signature(0, parameters, [], t.basic('u')),
    )
}

fn pointers(@inout t: Tree, count: i32) -> Node {
    var n = t.basic('l')
    for var i: i32 = 0; i < count; ++i {
        n = t.unary('P', n)
    }

    return n
}

fn doubled(@inout t: Tree, depth: i32) -> Node {
    var n = t.basic('l')
    for var i: i32 = 0; i < depth; ++i {
        n = t.tuple([n, n])
    }

    return n
}

fn main() -> i32 {
    var t:   Tree
    var i32_      = t.basic('l')
    var a         = t.root("a")
    var zoo       = t.root("zoo")
    var p0        = t.generic(0)
    var ident = t.function(
        'F',
        zoo,
        "ident",
        t.signature(0, [t.parameter(p0)], [], p0),
    )

    // the text, without a suffix
    // CHECK: {{^}}4096 4090 2 _KNFC1a1glllllll...4096{{$}}
    show(t, function(&t, a, "g", repeated(i32_, 4085)))
    // CHECK-NEXT: {{^}}4097 4091 2 _KDzfb452ec766b6a5e291f2efd6f40cea7cC0{{$}}
    show(t, function(&t, a, "g", repeated(i32_, 4086)))
    // CHECK-NEXT: {{^}}4114 4098 3 _KDzffee4c1e9d4151c1608ec564df8b8c7cNFC3zoo5identp_Ep_{{$}}
    show(t, t.instance(ident, [t.tuple(repeated(i32_, 4090))]))

    // the depth
    // CHECK-NEXT: {{^}}266 260 256 _KNFC1a1gPPPPPPP...266{{$}}
    show(t, function(&t, a, "g", [pointers(&t, 254)]))
    // CHECK-NEXT: {{^}}267 261 257 _KDz327b90348d4c562b28c1bc75a3894475C0{{$}}
    show(t, function(&t, a, "g", [pointers(&t, 255)]))
    // CHECK-NEXT: {{^}}278 263 257 _KDzb5b1f17baed3f17e0d03add89cab738cNFC3zoo5identp_Ep_{{$}}
    show(t, t.instance(ident, [pointers(&t, 255)]))

    // far past it, where a walk that recursed would be out of stack
    // CHECK-NEXT: {{^}}300012 300006 300002 _KDzf33b47763bc6ba5a234d2a2a1be373c1C0{{$}}
    show(t, function(&t, a, "g", [pointers(&t, 300000)]))

    // the steps: doubled tuples whose steps add up to the limit, then one i32
    var types: [Node]
    for depth in [14, 13, 10, 9, 6, 5, 2, 2] {
        types.push(doubled(&t, depth))
    }

    // CHECK-NEXT: {{^}}101 65536 29 _KNFC1a1fTTTTTTTTTTTTTTllEBj_EBi_EBh_EBg_EBf_EBe_EBd_EBc_EBb_EBa_EB9_EB8_EB7_EB7_Ba_Bb_Be_Bf_Bi_Bi_Eu{{$}}
    show(t, function(&t, a, "f", types))
    types.push(i32_)
    // CHECK-NEXT: {{^}}102 65537 29 _KDz2086e0f8df3aa33f0c665bf84f3a49d9C0{{$}}
    show(t, function(&t, a, "f", types))

    // the hint: none in the name, one over a limit itself, a path inside a
    // special, instances without their arguments
    // CHECK-NEXT: {{^}}261 257 257 _KDz289b3bd9ac1c9ef066bd78537cb42bd8C0{{$}}
    show(t, t.of_type('n', pointers(&t, 256)))
    // CHECK-NEXT: {{^}}4109 4101 1 _KDz67f882f52608ad5943d64b7ba5deba98C0{{$}}
    show(t, t.special("big", repeated(i32_, 4100)))
    var name: string
    for var i: i32 = 0; i < 4093; ++i {
        name.push('h')
    }

    // CHECK-NEXT: {{^}}4107 6 2 _KDz499ec89e4118f935f2a58417ac415320C0{{$}}
    show(t, function(&t, a, name, [i32_]))
    // CHECK-NEXT: {{^}}273 263 258 _KDz49fd98fe980d40435463adabe1aaa657C0{{$}}
    show(
        t,
        t.of_path(
            'g',
            t.nested('v', function(&t, a, "g", [pointers(&t, 255)]), "x"),
        ),
    )

    var arguments = repeated(i32_, 4100)
    arguments.push(t.nested('t', zoo, "Res"))
    // CHECK-NEXT: {{^}}4120 4106 3 _KDzcfc77d0c7b2252f2691176a24279cf42NtC3zoo3Res{{$}}
    show(t, t.special("big", arguments))
    var own      = t.nested('t', zoo, "Own")
    var instance = t.instance(own, [pointers(&t, 300)])
    var get = t.signature(
        'q',
        [t.parameter(t.instance(own, [p0])), t.parameter(t.instance(own, [i32_]))],
        [],
        p0,
    )

    // CHECK-NEXT: {{^}}339 325 303 _KDz31952ed2c93c8d8453681bbedb3bf618NFNtC3zoo3Own3getqBz_Bz_Ep_{{$}}
    show(t, t.function('F', instance, "get", get))
    // two conjuncts that differ in an argument are one in the hint
    var loud = t.nested('t', zoo, "Loud")
    var clause = t.qualifier(
        'r',
        [
            t.computed(t.implements(t.instance(own, [i32_]), loud)),
            t.computed(t.implements(t.instance(own, [t.basic('d')]), loud)),
            t.computed(t.implements(p0, loud)),
        ],
    )

    var say = t.signature(0, [t.parameter(p0)], [clause], t.basic('u'))
    // CHECK-NEXT: {{^}}369 349 302 _KDz4f0e8b16f7fc71a1faaf22e1e48ca28dNFC3zoo3sayp_EDrKXiNtBz_3OwnNtBz_4LoudKXip_BZ_EEu{{$}}
    show(t, t.instance(t.function('F', zoo, "say", say), [pointers(&t, 300)]))
    // an extension is no expression, and without its arguments the instance in
    // the clause is one: no hint. In an argument the hint drops, it is no matter
    var peek = t.computed(t.instance(t.extension(zoo, i32_, []), [i32_]))
    var on = t.signature(
        0,
        [t.parameter(p0)],
        [t.qualifier('r', [peek])],
        t.basic('u'),
    )

    // CHECK-NEXT: {{^}}333 317 302 _KDzffa3a1af82a36063f33cded2efeae3a7C0{{$}}
    show(t, t.instance(t.function('F', zoo, "on", on), [pointers(&t, 300)]))
    // CHECK-NEXT: {{^}}333 317 302 _KDz5fc82afff68eb0d21a118d7874bddaf4NFC3zoo5identp_Ep_{{$}}
    show(t, t.instance(ident, [pointers(&t, 300), peek]))
    // a name that is hashed already stays as it is
    // CHECK-NEXT: {{^}}4149 4105 2 _KDz000000000000...4149{{$}}
    show(
        t,
        t.hashed(
            "00000000000000000000000000000000",
            function(&t, zoo, "big", repeated(i32_, 4100)),
        ),
    )

    // CHECK-NEXT: {{^}}75 20483 27 _KNFC1a1fTTTTTTTTTTTTTllEBi_EBh_EBg_EBf_EBe_EBd_EBc_EBb_EBa_EB9_EB8_EB7_EEu{{$}}
    show(t, function(&t, a, "f", [doubled(&t, 13)]))
    // CHECK-NEXT: {{^}}100 655363 37 _KDz114126ea13cb954bc00339d6ac2a791aC0{{$}}
    show(t, function(&t, a, "f", [doubled(&t, 18)]))
    // CHECK-NEXT: {{^}}210 4294967295 81 _KDza25f7b88726fc720b203f44a81451b48C0{{$}}
    show(t, function(&t, a, "f", [doubled(&t, 40)]))
    // CHECK-NEXT: {{^}}1154 4294967295 400 _KDz1366d095e40065e28debbc65b6ee8523C0{{$}}
    show(t, function(&t, a, "f", [doubled(&t, 200)]))
    // the doubled types, the function around them, one repeat each
    for depth in [40, 200] {
        var w = try measure(t, function(&t, a, "f", [doubled(&t, depth)])) catch => return 1
        // CHECK-NEXT: linear
        // CHECK-NEXT: linear
        std::println(
            if (w.visits <= (4 * depth + 16) as u64) => "linear" else => f"{w.visits} visits",
        )
    }

    // the lowest offset has no positive twin
    var least = t.adjustment(i64::MIN, i64::MAX)
    // CHECK-NEXT: {{^}}_KDhn8000000000000000_v7fffffffffffffff_NtC3zoo3Own{{$}}
    std::println(try encode(t, t.thunk(least, own)) catch => "refused")
    // CHECK-NEXT: {{^}}_KDHnff_0_vn1_NtC3zoo3Own{{$}}
    std::println(
        try encode(
            t,
            t.covariant_thunk(t.adjustment(-255), t.adjustment(0, -1), own),
        )
        catch => "refused",
    )

    // a stamp has no limit
    // CHECK-NEXT: {{^}}4095{{$}}
    std::println(
        f"{(try stamp(t, function(&t, a, "g", repeated(i32_, 4086))) catch => "").size()}",
    )

    // the version is part of the name, no offset counts it
    // CHECK-NEXT: {{^}}_K12NFC1a1fTTllEB7_EEu{{$}}
    std::println(
        try encode(t, function(&t, a, "f", [doubled(&t, 2)]), 12) catch => "refused",
    )

    // its two bytes count against the limit, and it is in the hashed name,
    // with the hint and with C0
    // CHECK-NEXT: {{^}}_K12Dz34329045d74ce246836824d9a41921f3C0{{$}}
    std::println(
        try encode(t, function(&t, a, "g", repeated(i32_, 4084)), 12) catch => "refused",
    )

    // CHECK-NEXT: {{^}}_K12Dzd042589be40a705e5732e9a84f18b0c3NFC3zoo5identp_Ep_{{$}}
    std::println(
        try encode(t, t.instance(ident, [t.tuple(repeated(i32_, 4090))]), 12) catch => "refused",
    )

    // the hint check reads every node that holds an expression
    var odd = t.instance(t.extension(zoo, i32_, []), [i32_])
    var twice = t.function(
        'F',
        zoo,
        "twice",
        t.signature(0, [t.parameter(t.basic('j'))], [], t.basic('j')),
    )

    // CHECK-NEXT: {{^}}_KDz80a6d88c8418a2d6be8d16df764511b7C0{{$}}
    // CHECK-NEXT: {{^}}_KDzcafa33a6d1a781ea0af73392f2c8755aC0{{$}}
    // CHECK-NEXT: {{^}}_KDz3d44dfc89a0dd37361c0ee532875b32aC0{{$}}
    // CHECK-NEXT: {{^}}_KDz12f44252e0d1fabdd057e0539ee30d47C0{{$}}
    for holder in [
        t.cast(i32_, odd),
        t.call(twice, [odd]),
        t.field(odd, "x"),
        t.operation("neg", [odd]),
    ] {
        var holds = t.signature(
            0,
            [t.parameter(p0)],
            [t.qualifier('r', [t.computed(holder)])],
            t.basic('u'),
        )

        var guarded = t.instance(
            t.function('F', zoo, "on", holds),
            [pointers(&t, 300)],
        )

        std::println(try encode(t, guarded) catch => "refused")
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -I %S/../../Compiler -o %t.exe
// RUN: %t.exe | %FileCheck %s
