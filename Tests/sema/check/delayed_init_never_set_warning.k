// A local of a type with no default that nothing assigns or names, other than a
// type parameter no bound gives a default (generic_delayed_init.k), is accepted
// with no warning, whatever its type (a bool, a safe pointer, an enum with
// payloads, a record with no default constructor, an array of those). One that
// is named is SC179E at the use. The warning (SC001W) belongs to the type
// parameter alone.

enum Pay { A { x: i32 }, B }

class Arg {
    pub var n: i32

    fn Arg(self, n: i32) {
        self.n = n
    }
}

fn bool_never() {
    var b: bool
}

fn pointer_never() {
    var p: *i32
}

fn payload_never() {
    var e: Pay
}

fn record_never() {
    var a: Arg
}

fn array_never() {
    var m: [bool; 2]
}

fn loop_never() {
    for var i: i32 = 0; i < 2; ++i {
        var b: bool
    }
}

fn read_first() -> bool {
    var b: bool
    return b
}

fn assigned_only() {
    var b: bool
    b = true
}

fn has_default() {
    var n: i32
    var s: *i32?
}

fn main() -> i32 = 0

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="warning ["
// CHECK: delayed_init_never_set_warning.k:46:12: error [SC179E]: 'b' is used before it is initialized
// CHECK: delayed_init_never_set_warning.k:45:9: note [SC179N]: 'b' is declared here without an initializer, and 'bool' has no zero state: a default would have to guess true or false; assign it on every path before this use, or initialize it here
