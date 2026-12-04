// A bounded generic record named only as the qualifier of a static member
// (`Hold<i32, Road>::which`) is used there: its bound is checked at that
// expression and the witness the bound binds is emitted with the instance.
// The expression's own type is the member's, so no value of the record's
// type names the instance. An argument that does not meet the bound is an
// error at the expression, as it is where a value of the type is made.
interface HasNode {
    type Node
}

struct Road {
    var v: i32 = 0

    type Node = i64
}

struct <A, S impl HasNode> Hold {
    eval which: i32 = 1
}

fn main() -> i32 {
    var bad = Hold<i32, i64>::which                     // [bad]
    return Hold<i32, Road>::which - 1
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: bound_through_static_member.k:22:15: error [SC161E]: 'i64' does not conform to 'HasNode': it declares no associated type 'Node'
// CHECK-NEXT: bound_through_static_member.k:17:12: note [I900N]: required by this bound

// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: sed 's|.*// \[bad\]$||' %s > %t.k
// RUN: %kairo %t.k -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 0
