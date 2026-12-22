// A tree no source can cause stops the program with the builder and the values
// it was given: a second spelling, a missing name or member, a node in a place
// that takes another kind. One run for each, the number of the case is the
// argument.

import ABI::Mangle::{
    encode,
    stamp,
}
import ABI::Tree::{
    Node,
    Tree,
}
import std
import sys::args
import sys::os_str

fn symbol(const t: Tree, n: Node) -> Node {
    std::println(try encode(t, n) catch => "refused")
    return n
}

fn text(const t: Tree, n: Node) -> Node {
    std::println(try stamp(t, n) catch => "refused")
    return n
}

/// fn f() of module zoo with these qualifiers.
fn function(@inout t: Tree, const qualifiers: [Node]) -> Node {
    return t.function(
        'F',
        t.root("zoo"),
        "f",
        t.signature(0, [], qualifiers, t.basic('u')),
    )
}

fn malformed(which: i32) {
    var t:       Tree
    var zoo           = t.root("zoo")
    var i32_          = t.basic('l')
    var sig           = t.signature(0, [], [], i32_)
    var is_async      = t.qualifier('a', [])
    var three         = t.scalar(t.basic('j'), "3")
    var panics        = function(&t, [t.qualifier('p', [i32_])])
    var cxx           = t.nested('x', t.root("impl"), "g")
    match which {
        // CHECK: internal error: symbol tree: nested: 'f' in namespace 'F', which needs a signature
        case 0   { t.nested('F', zoo, "f") }
        // CHECK: internal error: symbol tree: function: 'T' in namespace 't', which has no signature
        case 1   { t.function('t', zoo, "T", sig) }
        // CHECK: internal error: symbol tree: function: node {{.*}} where a signature belongs
        case 2   { t.function('F', zoo, "f", i32_) }
        // CHECK: internal error: symbol tree: nested: 'T' in namespace '1', which needs a signature
        case 3   { t.nested('1', zoo, "T") }
        // CHECK: internal error: symbol tree: basic: 'g' is the letter of no primitive
        case 4   { t.basic('g') }
        // CHECK: internal error: symbol tree: named: '' is no primitive without a letter
        case 5   { t.named("") }
        // CHECK: internal error: symbol tree: named: 'usize' is no primitive without a letter
        case 6   { t.named("usize") }
        // CHECK: internal error: symbol tree: named: '...' is no primitive without a letter
        case 7   { t.named("...") }
        // CHECK: internal error: symbol tree: unary: 'Z' is the letter of no type with one operand
        case 8   { t.unary('Z', i32_) }
        // CHECK: internal error: symbol tree: unary: node {{.*}}'zoo') where a type belongs
        case 9   { t.unary('P', zoo) }
        // CHECK: internal error: symbol tree: unary: node {{.*}}'f') where a type belongs
        case 10  { t.unary('P', t.function('F', zoo, "f", sig)) }
        // CHECK: internal error: symbol tree: unary: node {{.*}} where a type belongs
        case 11  { t.unary('P', t.instance(t.nested('m', zoo, "m"), [])) }
        // CHECK: internal error: symbol tree: unary: node {{.*}} where a type belongs
        case 12  { t.unary('Q', t.hole(0, .Arguments)) }
        // CHECK: internal error: symbol tree: parametric: 'tuple' has a tag of its own or no name
        case 13  { t.parametric("tuple", [i32_]) }
        // CHECK: internal error: symbol tree: parametric: '' has a tag of its own or no name
        case 14  { t.parametric("", []) }
        // CHECK: internal error: symbol tree: foreign: a C++ type with an empty encoding
        case 15  { t.foreign("") }
        // CHECK: internal error: symbol tree: array: a length typed node {{.*}}, not 'j'
        case 16  { t.array(i32_, t.scalar(t.basic('y'), "3")) }
        // CHECK: internal error: symbol tree: scalar: '', negative false, is no spelling for a node {{.*}}
        case 17  { t.scalar(i32_, "") }
        // CHECK: internal error: symbol tree: scalar: '04', negative false,
        case 18  { t.scalar(i32_, "04") }
        // CHECK: internal error: symbol tree: scalar: '0', negative true,
        case 19  { t.scalar(i32_, "0", true) }
        // CHECK: internal error: symbol tree: scalar: 'BEEF', negative false,
        case 20  { t.scalar(i32_, "BEEF") }
        // CHECK: internal error: symbol tree: scalar: '4', negative true,
        case 21  { t.scalar(t.basic('y'), "4", true) }
        // CHECK: internal error: symbol tree: scalar: '3fc00000', negative true,
        case 22  { t.scalar(t.basic('f'), "3fc00000", true) }
        // CHECK: internal error: symbol tree: scalar: '686', negative false,
        case 23  { t.scalar(t.basic('e'), "686") }
        // CHECK: internal error: symbol tree: computed: node {{.*}} where an expression belongs
        case 24  { t.computed(i32_) }
        // CHECK: internal error: symbol tree: operation: an operator of 0 operands with no mnemonic
        case 25  { t.operation("", []) }
        // CHECK: internal error: symbol tree: query: a query of node {{.*}} with no name
        case 26  { t.query("", i32_) }
        // CHECK: internal error: symbol tree: field: a field of node {{.*}} with no name
        case 27  { t.field(t.generic(0), "") }
        // CHECK: internal error: symbol tree: conformance: node {{.*}} where an interface belongs
        case 28  { t.conformance(i32_, zoo) }
        // CHECK: internal error: symbol tree: signature: 'x' is no receiver
        case 29  { t.signature('x', [], [], i32_) }
        // CHECK: internal error: symbol tree: signature: the panic result node {{.*}} is returned by nothing
        case 30  { t.signature(0, [], [], t.parametric("panic", [i32_, i32_])) }
        // CHECK: internal error: symbol tree: signature: node {{.*}} and node
        case 31  { t.signature(0, [], [is_async, t.qualifier('a', [])], i32_) }
        // CHECK: internal error: symbol tree: parameter: 'x' is no mode
        case 32  { t.parameter(i32_, 'x') }
        // CHECK: internal error: symbol tree: qualifier: 'p' with no member
        case 33  { t.qualifier('p', []) }
        // CHECK: internal error: symbol tree: qualifier: 'c' with no member
        case 34  { t.qualifier('c', []) }
        // CHECK: internal error: symbol tree: qualifier: 'r' with no member
        case 35  { t.qualifier('r', []) }
        // CHECK: internal error: symbol tree: qualifier: 'a' with 1 members, it takes none
        case 36  { t.qualifier('a', [i32_]) }
        // CHECK: internal error: symbol tree: qualifier: node {{.*}}'riscv_vector_cc') is no contract name
        case 37  { t.qualifier('c', [t.named("riscv_vector_cc")]) }
        // CHECK: internal error: symbol tree: qualifier: 'P' is no qualifier letter
        case 38  { t.qualifier('P', [i32_]) }
        // CHECK: internal error: symbol tree: function_value: node {{.*}} on a function type
        case 39  { t.function_value(t.signature(0, [], [is_async], i32_)) }
        // CHECK: internal error: symbol tree: function_pointer: node {{.*}} on a function type
        case 40 {
            t.function_pointer(t.signature(0, [], [t.qualifier('y', [])], i32_))
        }

        // CHECK: internal error: symbol tree: function_pointer: node {{.*}} where a signature belongs
        case 41  { t.function_pointer(t.hole(0, .Signature)) }
        // CHECK: internal error: symbol tree: map_of: node {{.*}} where a hole of kind 1 belongs
        case 42  { t.map_of(i32_) }
        // CHECK: internal error: symbol tree: of_type: 'g' is no special of a type
        case 43  { t.of_type('g', i32_) }
        // CHECK: internal error: symbol tree: of_path: 'v' is no special of a path
        case 44  { t.of_path('v', zoo) }
        // CHECK: internal error: symbol tree: thunk: node {{.*}} where the target of a thunk belongs
        case 45  { t.thunk(t.adjustment(0), t.of_path('k', zoo)) }
        // CHECK: internal error: symbol tree: hashed: '0123' is not 32 hex digits
        case 46  { t.hashed("0123", zoo) }
        // CHECK: internal error: symbol tree: special: a special of 0 arguments with no name
        case 47  { t.special("", []) }
        // CHECK: internal error: symbol tree: encode: node {{[0-9]+}} is neither a path nor a special
        case 48  { symbol(t, i32_) }
        // CHECK: internal error: symbol tree: encode: a hole of level 3 in a symbol
        case 49  { symbol(t, t.instance(zoo, [t.hole(3, .Arguments)])) }
        // CHECK: internal error: symbol tree: stamp: node {{[0-9]+}} is neither a path nor a type
        case 50  { text(t, t.adjustment(0)) }
        // CHECK: internal error: symbol tree: nested: 'c' in namespace 'k', whose children have no name
        case 51  { t.nested('k', zoo, "c") }
        // CHECK: internal error: symbol tree: nested: 'end' in namespace 'd', whose children have no name
        case 52  { t.nested('d', zoo, "end") }
        // CHECK: internal error: symbol tree: function: 'make' in namespace 'C', whose children have no name
        case 53  { t.function('C', zoo, "make", sig) }
        // CHECK: internal error: symbol tree: unary: 'R' over node {{.*}}, which is const
        case 54  { t.unary('R', t.unary('R', i32_)) }
        // CHECK: internal error: symbol tree: parametric: 'volatile' with 1 arguments, or one of a wrong kind
        case 55  { t.parametric("volatile", [t.unary('R', i32_)]) }
        // CHECK: internal error: symbol tree: parametric: 'volatile' with 1 arguments, or one of a wrong kind
        case 56 {
            t.parametric("volatile", [t.parametric("volatile", [i32_])])
        }

        // CHECK: internal error: symbol tree: parametric: 'set' with 2 arguments, or one of a wrong kind
        case 57  { t.parametric("set", [i32_, i32_]) }
        // CHECK: internal error: symbol tree: parametric: 'yield' with 0 arguments, or one of a wrong kind
        case 58  { t.parametric("yield", []) }
        // CHECK: internal error: symbol tree: parametric: 'set' with 1 arguments, or one of a wrong kind
        case 59  { t.parametric("set", [three]) }
        // CHECK: internal error: symbol tree: parametric: 'panic' with 1 arguments, or one of a wrong kind
        case 60  { t.parametric("panic", [i32_]) }
        // CHECK: internal error: symbol tree: parametric: 'panic_yield' with 1 arguments, or one of a wrong kind
        case 61  { t.parametric("panic_yield", [i32_]) }
        // CHECK: internal error: symbol tree: parametric: 'cxx_fn' with 1 arguments, or one of a wrong kind
        case 62  { t.parametric("cxx_fn", [t.function_value(sig)]) }
        // CHECK: internal error: symbol tree: parametric: 'cxx_member' with 3 arguments, or one of a wrong kind
        case 63  { t.parametric("cxx_member", [i32_, i32_, i32_]) }
        // CHECK: internal error: symbol tree: parametric: 'cxx_array' with 2 arguments, or one of a wrong kind
        case 64  { t.parametric("cxx_array", [i32_, i32_]) }
        // CHECK: internal error: symbol tree: parametric: 'cxx_array' with 2 arguments, or one of a wrong kind
        case 65  { t.parametric("cxx_array", [i32_, t.computed(t.generic(0))]) }
        // CHECK: internal error: symbol tree: instance: node {{.*}} where a generic argument belongs
        case 66  { t.instance(zoo, [t.computed(three)]) }
        // CHECK: internal error: symbol tree: array: node {{.*}} where a constant belongs
        case 67  { t.array(i32_, t.computed(three)) }
        // CHECK: internal error: symbol tree: aggregate: node {{.*}} where a constant belongs
        case 68  { t.aggregate(i32_, [t.computed(t.aggregate(i32_, []))]) }
        // CHECK: internal error: symbol tree: qualifier: node {{.*}} is no conjunct
        case 69  { t.qualifier('r', [i32_]) }
        // CHECK: internal error: symbol tree: qualifier: node {{.*}} is no conjunct
        case 70  { t.qualifier('r', [three]) }
        // CHECK: internal error: symbol tree: encode: a 'r' qualifier whose members are empty
        case 71 {
            symbol(
                t,
                function(
                    &t,
                    [t.qualifier('r', [t.computed(t.operation("land", []))])],
                ),
            )
        }

        // CHECK: internal error: symbol tree: nested: node {{.*}} where a parent without a panic set belongs
        case 72  { t.nested('t', panics, "T") }
        // CHECK: internal error: symbol tree: function: node {{.*}} where a parent without a panic set belongs
        case 73  { t.function('F', t.instance(panics, [i32_]), "g", sig) }
        // CHECK: internal error: symbol tree: extension: node {{.*}} where a module path belongs
        case 74  { t.extension(panics, i32_, []) }
        // CHECK: internal error: symbol tree: impl_extension: node {{.*}} where a module path belongs
        case 75 {
            t.impl_extension(panics, i32_, t.nested('t', zoo, "Loud"), [])
        }

        // CHECK: internal error: symbol tree: extension: node {{.*}} where a module path belongs
        case 76  { t.extension(cxx, i32_, []) }
        // CHECK: internal error: symbol tree: instance: node {{.*}} where a path belongs
        case 77  { t.instance(cxx, [i32_]) }
        // CHECK: internal error: symbol tree: call: node {{.*}} where a path belongs
        case 78  { t.call(cxx, []) }
        // CHECK: internal error: symbol tree: computed: node {{.*}} where an expression belongs
        case 79  { t.computed(cxx) }
        // CHECK: internal error: symbol tree: of_path: node {{.*}} where a path belongs
        case 80  { t.of_path('g', cxx) }
        // CHECK: internal error: symbol tree: thunk: node {{.*}} where the target of a thunk belongs
        case 81  { t.thunk(t.adjustment(0), cxx) }
        // CHECK: internal error: symbol tree: encode: node {{[0-9]+}} is a C++ function, a parent only
        case 82  { symbol(t, cxx) }
        // CHECK: internal error: symbol tree: stamp: node {{[0-9]+}} is neither a path nor a type
        case 83  { text(t, cxx) }
        // CHECK: internal error: symbol tree: scalar: '68', negative true,
        case 84  { t.scalar(t.basic('e'), "68", true) }
        // CHECK: internal error: symbol tree: scalar: '1', negative true,
        case 85  { t.scalar(t.basic('b'), "1", true) }
        // CHECK: internal error: symbol tree: scalar: '5', negative true,
        case 86  { t.scalar(t.named("byte"), "5", true) }
        // CHECK: internal error: symbol tree: scalar: '5', negative true,
        case 87  { t.scalar(t.named("u256"), "5", true) }
        // CHECK: internal error: symbol tree: scalar: '5', negative true,
        case 88  { t.scalar(t.named("c_char8"), "5", true) }
        // CHECK: internal error: symbol tree: scalar: '5', negative true,
        case 89  { t.scalar(t.named("f16"), "5", true) }
        // CHECK: internal error: symbol tree: scalar: '5', negative true,
        case 90  { t.scalar(t.named("f128"), "5", true) }
        // CHECK: internal error: symbol tree: hashed: '0000000000000000000000000000000g' is not 32 hex digits
        case 91  { t.hashed("0000000000000000000000000000000g", zoo) }
        // CHECK: internal error: symbol tree: qualifier: 'u' with 1 members, it takes none
        case 92  { t.qualifier('u', [i32_]) }
        // CHECK: internal error: symbol tree: qualifier: 'y' with 1 members, it takes none
        case 93  { t.qualifier('y', [i32_]) }
        // CHECK: internal error: symbol tree: named: 'void' is no primitive without a letter
        case 94  { t.named("void") }
        // CHECK: internal error: symbol tree: parametric: 'nullable' has a tag of its own or no name
        case 95  { t.parametric("nullable", [i32_]) }
        // CHECK: internal error: symbol tree: parametric: 'cxx_member' with 1 arguments, or one of a wrong kind
        case 96  { t.parametric("cxx_member", [i32_]) }
        // CHECK: internal error: symbol tree: tuple: node {{.*}} where a type belongs
        case 97  { t.tuple([t.hole(0, .Operands), i32_]) }
        // CHECK: internal error: symbol tree: pack: node {{.*}} where a generic argument belongs
        case 98  { t.pack([t.hole(0, .Arguments)]) }
        // CHECK: internal error: symbol tree: conformance: node {{.*}} where an interface belongs
        case 99  { t.conformance(i32_, t.nested('m', zoo, "m")) }
        // CHECK: internal error: symbol tree: unary: node {{.*}}'x') where a type belongs
        case 100 { t.unary('P', t.nested('v', zoo, "x")) }
        // CHECK: internal error: symbol tree: unary: node {{.*}} where a type belongs
        case 101 { t.unary('P', t.nested('d', zoo, "")) }
        // CHECK: internal error: symbol tree: array: a length typed node {{.*}}, not 'j'
        case 102 { t.array(i32_, t.aggregate(t.basic('y'), [])) }
        // CHECK: internal error: symbol tree: extension: node {{.*}} and node
        case 103 { t.extension(zoo, i32_, [is_async, is_async]) }
        // CHECK: internal error: symbol tree: impl_extension: node {{.*}} and node
        case 104 {
            t.impl_extension(
                zoo,
                i32_,
                t.nested('t', zoo, "Loud"),
                [is_async, is_async],
            )
        }

        // CHECK: internal error: symbol tree: cast: node {{.*}}'zoo') where a type belongs
        case 105 { t.cast(zoo, t.generic(0)) }
        // CHECK: internal error: symbol tree: scalar: node {{.*}}'zoo') where a type belongs
        case 106 { t.scalar(zoo, "1") }
        // CHECK: internal error: symbol tree: derives_from: node {{.*}}'zoo') where a type belongs
        case 107 { t.derives_from(i32_, zoo) }
        // CHECK: internal error: symbol tree: temporary: node {{.*}} where a path belongs
        case 108 { t.temporary(0, i32_) }
        // CHECK: internal error: symbol tree: special: node {{.*}} where a generic argument belongs
        case 109 { t.special("big", [t.adjustment(0)]) }
        // CHECK: internal error: symbol tree: hashed: node {{.*}} where a path belongs
        case 110 { t.hashed("00000000000000000000000000000000", i32_) }
        default  { }
    }

    std::println(f"case {which} was accepted")
}

fn main() -> i32 {
    var given? = args::get(1)
    if given == null {
        return 1
    }

    malformed((os_str::to_string(given) ?? "").parse<i32>() ?? -1)
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell
// RUN: rm -f %t.exe
// RUN: %kairo %s -I %S/../../Compiler -o %t.exe
// RUN: for i in $(seq 0 110); do not --crash %t.exe $i || exit 1; done 2>&1 | %FileCheck --implicit-check-not=accepted %s
