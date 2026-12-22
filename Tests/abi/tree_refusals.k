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

    // a control character, U+007F, a C1 code point, bytes that are not UTF-8
    // CHECK-COUNT-2: {{^}}ForeignBytes ForeignBytes{{$}}
    // CHECK-COUNT-3: {{^}}PathBytes PathBytes{{$}}
    // CHECK-COUNT-2: {{^}}ForeignBytes ForeignBytes{{$}}
    // CHECK-COUNT-3: {{^}}PathBytes PathBytes{{$}}
    // CHECK-COUNT-2: {{^}}ForeignBytes ForeignBytes{{$}}
    // CHECK-COUNT-3: {{^}}PathBytes PathBytes{{$}}
    // CHECK-COUNT-2: {{^}}ForeignBytes ForeignBytes{{$}}
    // CHECK-COUNT-3: {{^}}PathBytes PathBytes{{$}}
    for name in [bytes([0x61, 0x00]), bytes([0x7F]), bytes([0xC2, 0x9F]), bytes([0xFF])] {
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
