// The operand of `sizeof` and `alignof` is a type or any expression, and a
// bare name is whichever the name is: a local, a parameter or a global
// makes it an expression, a type stays a type, and a name that is neither
// is an unknown type. The operand is never evaluated, so a moved value, a
// local read in an `eval` initializer and a value not yet assigned are all
// fine; only its type is read.

struct S { var a: i32 = 1; var b: i64 = 2 }
class Owner { var v: [i32] = [] }

fn consume(o: Owner) { }

var global_s = S()

fn names(s: S, n: u16) -> usize {
    var S = 1 as u8 // a local shadows the type
    return sizeof s + sizeof n + sizeof S + sizeof global_s + alignof n
}

fn unevaluated() -> usize {
    var o = Owner()
    consume(o)
    var later: i64
    var v = 5
    eval K = sizeof v
    return sizeof o + alignof o + sizeof later + K
}

fn misses() -> usize {
    return sizeof nope + sizeof nope.field
}

// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK-NOT: :{{1[0-9]|2[0-9]}}:{{[0-9]+}}: error
// CHECK: sizeof_operand.k:30:19: error [R021E]: unknown type name 'nope'
// CHECK: sizeof_operand.k:30:33: error [R020E]: use of undeclared identifier 'nope'
// CHECK-NOT: error
