// What source can cause and no name can hold is refused with its reason,
// wherever in the tree it stands, in a name and in a stamp.

import ABI::Mangle::{
    encode,
    stamp,
}
import ABI::Tree::{
    Node,
    Refusal,
    Tree,
    Unencodable,
}
import std

fn reason(e: Unencodable) -> string {
    match e.why {
        case .Expression        { return "Expression" }
        case .PanicUnknown      { return "PanicUnknown" }
        case .ForeignBytes      { return "ForeignBytes" }
        case .ForeignLossy      { return "ForeignLossy" }
        case .ForeignConvention { return "ForeignConvention" }
        case .PathBytes         { return "PathBytes" }
    }
}

fn bytes(const b: [u8]) -> string {
    return string::from_bytes_unchecked(unwrap!(b.c_ptr()), b.size())
}

/// The name and the stamp of zoo::Box of one argument.
fn show(@inout t: Tree, argument: Node) {
    var box  = t.instance(t.nested('t', t.root("zoo"), "Box"), [argument])
    var name = try encode(t, box) catch e: Unencodable => reason(e)
    var text = try stamp(t, box) catch e: Unencodable => reason(e)
    std::println(f"{name} {text}")
}

/// Whether zoo::Box of `argument` has a name and a stamp, both too long to print.
fn bound(@inout t: Tree, argument: Node) {
    var box  = t.instance(t.nested('t', t.root("zoo"), "Box"), [argument])
    var name = try encode(t, box) catch e: Unencodable => reason(e)
    var text = try stamp(t, box) catch e: Unencodable => reason(e)
    if name.size() > 32 {
        name = "named"
    }

    if text.size() > 32 {
        text = "named"
    }

    std::println(f"{name} {text}")
}

fn main() -> i32 {
    var t:   Tree
    var i32_      = t.basic('l')
    var none      = t.basic('u')

    // CHECK: {{^}}Expression Expression{{$}}
    show(
        &t,
        t.computed(t.operation("add", [t.generic(0), t.refused(.Expression)])),
    )

    // CHECK-NEXT: {{^}}PanicUnknown PanicUnknown{{$}}
    show(
        &t,
        t.function_value(
            t.signature(
                0,
                [],
                [t.qualifier('p', [i32_, t.refused(.PanicUnknown)])],
                none,
            ),
        ),
    )

    // CHECK-NEXT: {{^}}ForeignLossy ForeignLossy{{$}}
    show(&t, t.unary('P', t.refused(.ForeignLossy)))
    // CHECK-NEXT: {{^}}ForeignConvention ForeignConvention{{$}}
    show(
        &t,
        t.function_pointer(
            t.signature(
                0,
                [],
                [t.qualifier('c', [t.convention("riscv_vector_cc")])],
                none,
            ),
        ),
    )

    // CHECK-NEXT: {{^}}_KINtC3zoo3BoxLEDcw10vectorcallEEuE INtC3zoo3BoxLEDcw10vectorcallEEuE{{$}}
    show(
        &t,
        t.function_pointer(
            t.signature(
                0,
                [],
                [t.qualifier('c', [t.convention("vectorcall")])],
                none,
            ),
        ),
    )

    // two refused qualifiers are no repeated qualifier
    // CHECK-NEXT: {{^}}Expression Expression{{$}}
    show(
        &t,
        t.function_value(
            t.signature(
                0,
                [],
                [t.refused(.Expression), t.refused(.Expression)],
                none,
            ),
        ),
    )

    // a negative value of a type that is signed on some target
    // CHECK-NEXT: {{^}}_KINtC3zoo3BoxKw6c_charn5_E INtC3zoo3BoxKw6c_charn5_E{{$}}
    show(&t, t.scalar(t.named("c_char"), "5", true))
    // CHECK-NEXT: {{^}}_KINtC3zoo3BoxKw4i256n5_E INtC3zoo3BoxKw4i256n5_E{{$}}
    show(&t, t.scalar(t.named("i256"), "5", true))

    // the places of an expression, a shared operand counted at each use: n
    // additions of a value to itself have 2^(n+1) - 1
    var deep: [Node] = [t.generic(0)]
    for var i: usize = 0; i < 60; ++i {
        deep.push(t.operation("add", [deep[i], deep[i]]))
    }

    var most = t.operation("neg", [deep[15]]) // 65536 places
    var over = t.operation("neg", [most])
    // CHECK-NEXT: {{^}}named named{{$}}
    bound(&t, t.computed(deep[15]))
    // CHECK-NEXT: {{^}}named named{{$}}
    bound(&t, t.computed(most))
    // CHECK-NEXT: {{^}}Expression Expression{{$}}
    bound(&t, t.computed(over))
    // CHECK-NEXT: {{^}}Expression Expression{{$}}
    bound(&t, t.computed(deep[16]))
    // CHECK-NEXT: {{^}}Expression Expression{{$}}
    bound(&t, t.computed(deep[60]))
    // inside every node that holds a constant
    // CHECK-COUNT-3: {{^}}Expression Expression{{$}}
    bound(&t, t.pack([t.computed(deep[60])]))
    show(&t, t.array(i32_, t.computed(deep[60])))
    var clause = t.qualifier('r', [t.computed(deep[60])])
    show(&t, t.function_value(t.signature(0, [], [clause], none)))
    // a list with a computed element counts with its elements
    var list = t.computed(t.generic(0))
    for var i: i32 = 0; i < 60; ++i {
        list = t.aggregate(i32_, [list, list])
    }

    // CHECK-NEXT: {{^}}Expression Expression{{$}}
    bound(&t, list)
    // an evaluated value is as large as its data, whatever holds it
    var values = t.aggregate(i32_, [Node]::filled(70000, t.scalar(i32_, "1")))

    // CHECK-NEXT: {{^}}named named{{$}}
    bound(&t, t.computed(t.operation("add", [t.generic(0), values])))
    // CHECK-NEXT: {{^}}named named{{$}}
    bound(&t, values)
    // the conjuncts of a clause are the expressions, not the `&&` over them
    var both = t.implements(t.generic(0), t.nested('t', t.root("zoo"), "Loud"))
    for var i: i32 = 0; i < 60; ++i {
        both = t.operation("land", [both, both])
    }

    var split = t.qualifier('r', [t.computed(both)])
    // CHECK-NEXT: {{^}}_KINtC3zoo3BoxFEDrKXip_NtB2_4LoudEEuE INtC3zoo3BoxFEDrKXip_NtB2_4LoudEEuE{{$}}
    show(&t, t.function_value(t.signature(0, [], [split], none)))

    // a control character, U+007F, a C1 code point, bytes that are not UTF-8,
    // a surrogate among them
    // CHECK-COUNT-2: {{^}}ForeignBytes ForeignBytes{{$}}
    // CHECK-COUNT-3: {{^}}PathBytes PathBytes{{$}}
    // CHECK-COUNT-2: {{^}}ForeignBytes ForeignBytes{{$}}
    // CHECK-COUNT-3: {{^}}PathBytes PathBytes{{$}}
    // CHECK-COUNT-2: {{^}}ForeignBytes ForeignBytes{{$}}
    // CHECK-COUNT-3: {{^}}PathBytes PathBytes{{$}}
    // CHECK-COUNT-2: {{^}}ForeignBytes ForeignBytes{{$}}
    // CHECK-COUNT-3: {{^}}PathBytes PathBytes{{$}}
    // CHECK-COUNT-2: {{^}}ForeignBytes ForeignBytes{{$}}
    // CHECK-COUNT-3: {{^}}PathBytes PathBytes{{$}}
    for name in [
        bytes([0x61, 0x00]),
        bytes([0x7F]),
        bytes([0xC2, 0x9F]),
        bytes([0xFF]),
        bytes([0xED, 0xB0, 0x80]),
    ] {
        show(&t, t.foreign(name))
        show(&t, t.nested('k', t.nested('x', t.root("zoo"), name), ""))
        show(&t, t.nested('t', t.root(name), "T"))
        show(&t, t.computed(t.field(t.generic(0), name)))
        show(&t, t.parametric(name, []))
    }

    // the whole declaration at once
    // CHECK-NEXT: {{^}}PanicUnknown{{$}}
    std::println(
        try encode(t, t.refused(.PanicUnknown)) catch e: Unencodable => reason(e),
    )

    // CHECK-NEXT: {{^}}1{{$}}
    std::println(f"{sizeof(Unencodable)}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -I %S/../../Compiler -o %t.exe
// RUN: %t.exe | %FileCheck %s
