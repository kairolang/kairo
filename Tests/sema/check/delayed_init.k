// Delayed initialization: a local declared without an initializer whose
// type has no default (`bool`, an enum with payloads, a record with no
// default constructor) holds no object until a whole assignment builds it.
// It is accepted when every use is reached only after an assignment, on
// every path. A use on a path that has not assigned it is SC179E at the
// use, once per binding, with a note at the declaration: a read, its
// address, a write to a part of it, `finally()`. A local nothing assigns
// is SC179E at its declaration, as is one that cannot be built later: a
// local of a constructor, one assigned only in a `finally` body, one with a
// `label!` in its scope.

enum Pay { A { x: i32 }, B }
class Arg { pub var n: i32
    fn Arg(self, n: i32) { self.n = n } }
class Res {
    pub var id: i32 = 0
    fn Res(self, id: i32) { self.id = id }
    fn op finally(self) { }
}
class <T> Box { pub var v: T }

fn use_bool(b: bool) { }
fn use_arg(a: *Arg) { }
fn cond() -> bool { return true }
fn may(x: i32) panic -> i32 {
    if x > 0 { panic "boom" }
    return x
}

// --- accepted --------------------------------------------------------------

fn both_branches(c: bool) -> bool {
    var ok: bool
    if c { ok = true } else { ok = false }
    return ok
}

fn straight() -> i32 {
    var a: Arg
    a = Arg(1)
    a = Arg(2)
    return a.n
}

fn every_arm(n: i32) -> bool {
    var b: bool
    match n {
        case 0 { b = false }
        default { b = true }
    }
    return b
}

fn in_loop() {
    for var i: i32 = 0; i < 3; ++i {
        var b: bool
        b = i > 0
        use_bool(b)
    }
}

fn early_return(c: bool) -> i32 {
    var a: Arg
    if c { return 0 }
    a = Arg(2)
    return a.n
}

fn try_and_catch(x: i32) -> i32 {
    var a: Arg
    try {
        a = Arg(may(x))
    } catch {
        a = Arg(0)
    }
    return a.n
}

fn payload() {
    var p: Pay
    p = Pay::B
}

fn instance() -> bool {
    var b: Box<bool>
    b = Box<bool>{ v: true }
    return b.v
}

fn never_read(c: bool) {
    var k: bool
    if c { k = true }
}

fn then_finally() {
    var r: Res
    r = Res(1)
    r.finally()
}

// --- rejected --------------------------------------------------------------

fn one_branch(c: bool) -> bool {
    var ok: bool
    if c { ok = true }
    return ok
}

fn before() {
    var a: Arg
    use_arg(&a)
    a = Arg(1)
}

fn part_write() {
    var a: Arg
    a.n = 3
    a = Arg(1)
}

fn loop_maybe() -> bool {
    var b: bool
    while cond() { b = true }
    return b
}

fn finally_before() {
    var r: Res
    r.finally()
    r = Res(1)
}

fn try_only(x: i32) -> i32 {
    var a: Arg
    try {
        a = Arg(may(x))
    } catch {
        use_bool(false)
    }
    return a.n
}

fn once(c: bool) {
    var b: bool
    if c { b = true }
    use_bool(b)
    use_bool(b)
}

fn never() {
    var b: bool
}

class InCtor {
    pub var n: i32
    fn InCtor(self) {
        var b: bool
        b = true
        self.n = 1
    }
}

fn in_finally_body() {
    var b: bool
    finally { b = true }
}

fn with_label() {
    var b: bool
    label!(again)
    b = true
    use_bool(b)
}

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------

// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: delayed_init.k:106:12: error [SC179E]: 'ok' is used before it is initialized on every path
// CHECK: delayed_init.k:104:9: note [SC179N]: 'ok' is declared here without an initializer, and 'bool' has no zero state: a default would have to guess true or false; assign it on every path before this use, or initialize it here
// CHECK: delayed_init.k:111:14: error [SC179E]: 'a' is used before it is initialized{{$}}
// CHECK: delayed_init.k:110:9: note [SC179N]: 'a' is declared here without an initializer, and 'Arg' has no default constructor (declare 'fn Arg(self)'); assign it on every path before this use, or initialize it here
// CHECK: delayed_init.k:117:5: error [SC179E]: 'a' is used before it is initialized{{$}}
// CHECK: delayed_init.k:116:9: note [SC179N]: 'a' is declared here without an initializer
// CHECK: delayed_init.k:124:12: error [SC179E]: 'b' is used before it is initialized on every path
// CHECK: delayed_init.k:122:9: note [SC179N]: 'b' is declared here without an initializer
// CHECK: delayed_init.k:129:5: error [SC179E]: 'r' is used before it is initialized{{$}}
// CHECK: delayed_init.k:128:9: note [SC179N]: 'r' is declared here without an initializer, and 'Res' has no default constructor (declare 'fn Res(self)'); assign it on every path before this use, or initialize it here
// CHECK: delayed_init.k:140:12: error [SC179E]: 'a' is used before it is initialized on every path
// CHECK: delayed_init.k:134:9: note [SC179N]: 'a' is declared here without an initializer
// CHECK: delayed_init.k:146:14: error [SC179E]: 'b' is used before it is initialized on every path
// CHECK: delayed_init.k:144:9: note [SC179N]: 'b' is declared here without an initializer
// CHECK: delayed_init.k:151:5: error [SC179E]: 'b' is declared without an initializer, and 'bool' has no zero state: a default would have to guess true or false; Kairo has no uninitialized variables
// CHECK: delayed_init.k:157:9: error [SC179E]: 'b' is declared without an initializer, and 'bool' has no zero state: a default would have to guess true or false; Kairo has no uninitialized variables
// CHECK: delayed_init.k:164:5: error [SC179E]: 'b' is declared without an initializer, and 'bool' has no zero state: a default would have to guess true or false; Kairo has no uninitialized variables
// CHECK: delayed_init.k:169:5: error [SC179E]: 'b' is declared without an initializer, and 'bool' has no zero state: a default would have to guess true or false; Kairo has no uninitialized variables
