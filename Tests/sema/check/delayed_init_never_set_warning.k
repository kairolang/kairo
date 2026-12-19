// A local that holds no object until a whole assignment builds it, and that
// nothing assigns or names, can never hold one: its declaration is warned,
// whatever its type (a bool, a safe pointer, an enum with payloads, a record
// with no default constructor, an array of those). One that is named is
// SC179E at the use and draws no warning; one that is assigned is not warned,
// nor is one whose type has a default.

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
// CHECK: delayed_init_never_set_warning.k:19:9: warning [SC001W]: 'b' is declared without an initializer, and nothing assigns or uses it
// CHECK: delayed_init_never_set_warning.k:23:9: warning [SC001W]: 'p' is declared without an initializer, and nothing assigns or uses it
// CHECK: delayed_init_never_set_warning.k:27:9: warning [SC001W]: 'e' is declared without an initializer, and nothing assigns or uses it
// CHECK: delayed_init_never_set_warning.k:31:9: warning [SC001W]: 'a' is declared without an initializer, and nothing assigns or uses it
// CHECK: delayed_init_never_set_warning.k:35:9: warning [SC001W]: 'm' is declared without an initializer, and nothing assigns or uses it
// CHECK: delayed_init_never_set_warning.k:40:13: warning [SC001W]: 'b' is declared without an initializer, and nothing assigns or uses it
// CHECK: delayed_init_never_set_warning.k:46:12: error [SC179E]: 'b' is used before it is initialized
// CHECK: delayed_init_never_set_warning.k:45:9: note [SC179N]: 'b' is declared here without an initializer, and 'bool' has no zero state: a default would have to guess true or false; assign it on every path before this use, or initialize it here
