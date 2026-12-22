// A nullable pointer read into a generic body's non-null `*T` needs its null
// check as it does into a written pointer type: SC265E in the template, not
// an error at an instance. A checked value and a `*T?` target are fine.

class Node {
    var n: i32
}

fn <T> bound(r: *Node?) {
    var u: *T = r
}

fn <T> returned(r: *Node?) -> *T {
    return r
}

fn <T> checked(r: *Node?) {
    if r? {
        var u: *T = r
    }

}

fn <T> kept(r: *T?) {
    var v: *T? = r
}

fn main() -> i32 {
    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: generic_pointer_target.k:[[#]]:[[#]]: error [SC265E]: 'r' may be null here
// CHECK: generic_pointer_target.k:[[#]]:[[#]]: error [SC265E]: 'r' may be null here
