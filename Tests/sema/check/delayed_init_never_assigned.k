// A local declared without an initializer whose type has no default, and
// that nothing in its scope assigns, holds no object for its whole scope.
// The declaration alone is accepted, whatever the type: `bool`, an enum
// with payloads, a record with no default constructor, a fixed-size array
// of those, a record that is only forward-declared. Every use of it is
// SC179E at the use, with a note at the declaration: a read, a copy, its
// address, `typeof`, a write to a part of it, `finally()`.
// A local whose storage is fixed where it is declared keeps the error at
// its declaration: a `const`, a C-style `for`'s variable, a local of a
// constructor, of a `finally` body or of an `eval` function.

enum Pay { A { x: i32 }, B }
class Arg {
    pub var n: i32
    fn Arg(self, n: i32) {
        self.n = n
    }
}

class Res {
    pub var id: i32 = 0
    fn Res(self, id: i32) {
        self.id = id
    }

    @move fn Res(self, other: Self) = default
    fn op finally(self) { }
}

struct Fwd

fn use_bool(b: bool) { }
fn use_arg(a: *Arg) { }

// --- accepted --------------------------------------------------------------

fn unused() {
    var b: bool
    var a: Arg
    var p: Pay
    var r: Res
    var m: [bool; 2]
    var o: [Arg; 2]
    var f: Fwd
}

fn in_branch(c: bool) -> i32 {
    if c {
        var b: bool
        return 1
    }

    return 0
}

// --- rejected at the use ---------------------------------------------------

fn read() {
    var b: bool
    use_bool(b)
}

fn copy() {
    var b: bool
    var c       = b
}

fn address() {
    var a: Arg
    use_arg(&a)
}

fn type_of() {
    var b: bool
    var t: typeof b = true
}

fn part() {
    var a: Arg
    a.n = 1
}

fn ended() {
    var r: Res
    r.finally()
}

// --- rejected at the declaration -------------------------------------------

fn constant() {
    const k: bool
}

fn c_for() {
    for var i: bool; false; i = true { }
}

class InCtor {
    pub var n: i32
    fn InCtor(self) {
        var b: bool
        self.n = 1
    }
}

fn in_finally_body() {
    finally {
        var b: bool
    }
}

eval fn folded() -> i32 {
    var b: bool
    return 1
}

fn main() -> i32 {
    return folded()
}

// --- lit wiring -----------------------------------------------------------

// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="warning ["
// CHECK-DAG: delayed_init_never_assigned.k:60:14: error [SC179E]: 'b' is used before it is initialized{{$}}
// CHECK-DAG: delayed_init_never_assigned.k:59:9: note [SC179N]: 'b' is declared here without an initializer, and 'bool' has no zero state: a default would have to guess true or false; assign it on every path before this use, or initialize it here
// CHECK-DAG: delayed_init_never_assigned.k:65:19: error [SC179E]: 'b' is used before it is initialized{{$}}
// CHECK-DAG: delayed_init_never_assigned.k:64:9: note [SC179N]: 'b' is declared here without an initializer
// CHECK-DAG: delayed_init_never_assigned.k:70:14: error [SC179E]: 'a' is used before it is initialized{{$}}
// CHECK-DAG: delayed_init_never_assigned.k:69:9: note [SC179N]: 'a' is declared here without an initializer, and 'Arg' has no default constructor (declare 'fn Arg(self)'); assign it on every path before this use, or initialize it here
// CHECK-DAG: delayed_init_never_assigned.k:75:19: error [SC179E]: 'b' is used before it is initialized{{$}}
// CHECK-DAG: delayed_init_never_assigned.k:74:9: note [SC179N]: 'b' is declared here without an initializer
// CHECK-DAG: delayed_init_never_assigned.k:80:5: error [SC179E]: 'a' is used before it is initialized{{$}}
// CHECK-DAG: delayed_init_never_assigned.k:79:9: note [SC179N]: 'a' is declared here without an initializer
// CHECK-DAG: delayed_init_never_assigned.k:85:5: error [SC179E]: 'r' is used before it is initialized{{$}}
// CHECK-DAG: delayed_init_never_assigned.k:84:9: note [SC179N]: 'r' is declared here without an initializer, and 'Res' has no default constructor (declare 'fn Res(self)'); assign it on every path before this use, or initialize it here
// CHECK-DAG: delayed_init_never_assigned.k:91:5: error [SC179E]: 'k' is declared without an initializer, and 'bool' has no zero state: a default would have to guess true or false; Kairo has no uninitialized variables
// CHECK-DAG: delayed_init_never_assigned.k:95:9: error [SC179E]: 'i' is declared without an initializer, and 'bool' has no zero state: a default would have to guess true or false; Kairo has no uninitialized variables
// CHECK-DAG: delayed_init_never_assigned.k:101:9: error [SC179E]: 'b' is declared without an initializer, and 'bool' has no zero state: a default would have to guess true or false; Kairo has no uninitialized variables
// CHECK-DAG: delayed_init_never_assigned.k:108:9: error [SC179E]: 'b' is declared without an initializer, and 'bool' has no zero state: a default would have to guess true or false; Kairo has no uninitialized variables
// CHECK-DAG: delayed_init_never_assigned.k:113:5: error [SC179E]: 'b' is declared without an initializer, and 'bool' has no zero state: a default would have to guess true or false; Kairo has no uninitialized variables
