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

fn malformed(which: i32) {
    var t:       Tree
    var zoo           = t.root("zoo")
    var i32_          = t.basic('l')
    var sig           = t.signature(0, [], [], i32_)
    var is_async      = t.qualifier('a', [])
    match which {
        // CHECK: internal error: symbol tree: nested: 'f' in namespace 'F', which needs a signature
        case 0  { t.nested('F', zoo, "f") }
        // CHECK: internal error: symbol tree: function: 'T' in namespace 't', which has no signature
        case 1  { t.function('t', zoo, "T", sig) }
        // CHECK: internal error: symbol tree: function: node {{.*}} where a signature belongs
        case 2  { t.function('F', zoo, "f", i32_) }
        // CHECK: internal error: symbol tree: nested: 'T' in namespace '1', which needs a signature
        case 3  { t.nested('1', zoo, "T") }
        // CHECK: internal error: symbol tree: basic: 'g' is the letter of no primitive
        case 4  { t.basic('g') }
        // CHECK: internal error: symbol tree: named: '' is no primitive without a letter
        case 5  { t.named("") }
        // CHECK: internal error: symbol tree: named: 'usize' is no primitive without a letter
        case 6  { t.named("usize") }
        // CHECK: internal error: symbol tree: named: '...' is no primitive without a letter
        case 7  { t.named("...") }
        // CHECK: internal error: symbol tree: unary: 'Z' is the letter of no type with one operand
        case 8  { t.unary('Z', i32_) }
        // CHECK: internal error: symbol tree: unary: node {{.*}}'zoo') where a type belongs
        case 9  { t.unary('P', zoo) }
        // CHECK: internal error: symbol tree: unary: node {{.*}}'f') where a type belongs
        case 10 { t.unary('P', t.function('F', zoo, "f", sig)) }
        // CHECK: internal error: symbol tree: unary: node {{.*}} where a type belongs
        case 11 { t.unary('P', t.instance(t.nested('m', zoo, "m"), [])) }
        // CHECK: internal error: symbol tree: unary: node {{.*}} where a type belongs
        case 12 { t.unary('Q', t.hole(0, .Arguments)) }
        // CHECK: internal error: symbol tree: parametric: 'tuple' has a tag of its own or no name
        case 13 { t.parametric("tuple", [i32_]) }
        // CHECK: internal error: symbol tree: parametric: '' has a tag of its own or no name
        case 14 { t.parametric("", []) }
        // CHECK: internal error: symbol tree: foreign: a C++ type with an empty encoding
        case 15 { t.foreign("") }
        // CHECK: internal error: symbol tree: array: a length typed node {{.*}}, not 'j'
        case 16 { t.array(i32_, t.scalar(t.basic('y'), "3")) }
        // CHECK: internal error: symbol tree: scalar: '', negative false, is no spelling for a node {{.*}}
        case 17 { t.scalar(i32_, "") }
        // CHECK: internal error: symbol tree: scalar: '04', negative false,
        case 18 { t.scalar(i32_, "04") }
        // CHECK: internal error: symbol tree: scalar: '0', negative true,
        case 19 { t.scalar(i32_, "0", true) }
        // CHECK: internal error: symbol tree: scalar: 'BEEF', negative false,
        case 20 { t.scalar(i32_, "BEEF") }
        // CHECK: internal error: symbol tree: scalar: '4', negative true,
        case 21 { t.scalar(t.basic('y'), "4", true) }
        // CHECK: internal error: symbol tree: scalar: '3fc00000', negative true,
        case 22 { t.scalar(t.basic('f'), "3fc00000", true) }
        // CHECK: internal error: symbol tree: scalar: '686', negative false,
        case 23 { t.scalar(t.basic('e'), "686") }
        // CHECK: internal error: symbol tree: computed: node {{.*}} where an expression belongs
        case 24 { t.computed(i32_) }
        // CHECK: internal error: symbol tree: operation: an operator of 0 operands with no mnemonic
        case 25 { t.operation("", []) }
        // CHECK: internal error: symbol tree: query: a query of node {{.*}} with no name
        case 26 { t.query("", i32_) }
        // CHECK: internal error: symbol tree: field: a field of node {{.*}} with no name
        case 27 { t.field(t.generic(0), "") }
        // CHECK: internal error: symbol tree: conformance: node {{.*}} where an interface belongs
        case 28 { t.conformance(i32_, zoo) }
        // CHECK: internal error: symbol tree: signature: 'x' is no receiver
        case 29 { t.signature('x', [], [], i32_) }
        // CHECK: internal error: symbol tree: signature: the panic result node {{.*}} is returned by nothing
        case 30 { t.signature(0, [], [], t.parametric("panic", [i32_, i32_])) }
        // CHECK: internal error: symbol tree: signature: node {{.*}} and node
        case 31 { t.signature(0, [], [is_async, t.qualifier('a', [])], i32_) }
        // CHECK: internal error: symbol tree: parameter: 'x' is no mode
        case 32 { t.parameter(i32_, 'x') }
        // CHECK: internal error: symbol tree: qualifier: 'p' with no member
        case 33 { t.qualifier('p', []) }
        // CHECK: internal error: symbol tree: qualifier: 'c' with no member
        case 34 { t.qualifier('c', []) }
        // CHECK: internal error: symbol tree: qualifier: 'r' with no member
        case 35 { t.qualifier('r', []) }
        // CHECK: internal error: symbol tree: qualifier: 'a' with 1 members, it takes none
        case 36 { t.qualifier('a', [i32_]) }
        // CHECK: internal error: symbol tree: qualifier: node {{.*}}'riscv_vector_cc') is no contract name
        case 37 { t.qualifier('c', [t.named("riscv_vector_cc")]) }
        // CHECK: internal error: symbol tree: qualifier: 'P' is no qualifier letter
        case 38 { t.qualifier('P', [i32_]) }
        // CHECK: internal error: symbol tree: function_value: node {{.*}} on a function type
        case 39 { t.function_value(t.signature(0, [], [is_async], i32_)) }
        // CHECK: internal error: symbol tree: function_pointer: node {{.*}} on a function type
        case 40 {
            t.function_pointer(t.signature(0, [], [t.qualifier('y', [])], i32_))
        }

        // CHECK: internal error: symbol tree: function_pointer: node {{.*}} where a signature belongs
        case 41 { t.function_pointer(t.hole(0, .Signature)) }
        // CHECK: internal error: symbol tree: map_of: node {{.*}} where a hole of kind 1 belongs
        case 42 { t.map_of(i32_) }
        // CHECK: internal error: symbol tree: of_type: 'g' is no special of a type
        case 43 { t.of_type('g', i32_) }
        // CHECK: internal error: symbol tree: of_path: 'v' is no special of a path
        case 44 { t.of_path('v', zoo) }
        // CHECK: internal error: symbol tree: thunk: node {{.*}} where the target of a thunk belongs
        case 45 { t.thunk(t.adjustment(0), t.of_path('k', zoo)) }
        // CHECK: internal error: symbol tree: hashed: '0123' is not 32 hex digits
        case 46 { t.hashed("0123", zoo) }
        // CHECK: internal error: symbol tree: special: a special of 0 arguments with no name
        case 47 { t.special("", []) }
        // CHECK: internal error: symbol tree: encode: node {{[0-9]+}} is neither a path nor a special
        case 48 { symbol(t, i32_) }
        // CHECK: internal error: symbol tree: encode: a hole of level 3 in a symbol
        case 49 { symbol(t, t.instance(zoo, [t.hole(3, .Arguments)])) }
        // CHECK: internal error: symbol tree: stamp: node {{[0-9]+}} is neither a path nor a type
        case 50 { text(t, t.adjustment(0)) }
        default { }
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
// RUN: for i in $(seq 0 50); do not --crash %t.exe $i || exit 1; done 2>&1 | %FileCheck --implicit-check-not=accepted %s
