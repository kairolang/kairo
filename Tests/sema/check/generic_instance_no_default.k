// An instance of a generic record that declares no constructor is judged by
// its own fields: the pattern's, read through the instance's arguments. A
// field whose type is a generic parameter is not held to a default at the
// generic declaration, so an instance whose argument has none (`bool`, an
// enum with payloads, a record with no default constructor) cannot be
// built from nothing: `Box<Pay>()` and a brace initializer that leave the
// field out are errors naming the field. A `bool` argument leaves the
// field unset to its first read instead, a base's field of a class that
// declares no constructor included. An instance whose argument has a
// default, and a use that is still generic, are accepted.

class <T> Box { pub var v: T }
struct <T> Cell { var v: T  var n: i32 }
enum Pay { A { x: i32 }, B }
class Arg { pub var n: i32
    fn Arg(self, n: i32) { self.n = n } }

struct Holds { var b: Box<bool> }
class Kid derives Box<bool> { }

fn <T> generic() -> i32 {
    var a: Box<T>
    return 0
}

fn main() -> i32 {
    var a: Box<bool>
    var b = Box<bool>{}
    var c = Box<bool>()
    var d: Box<Pay>
    var e: Cell<Arg>
    var f: Box<Box<bool>>
    var g: [Box<bool>; 2]
    var h = Cell<bool>{ n: 1 }
    var ok1: Box<i32>
    var ok2 = Box<i32>{}
    var ok3 = Box<i32>()
    var ok4 = Box<bool>{ v: true }
    var ok5: Box<bool?>
    var ok6 = Cell<bool>{ v: false }
    if a.v { return 1 }
    return generic<bool>()
}

// --- lit wiring -----------------------------------------------------------

// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: generic_instance_no_default.k:41:8: error [SC179E]: 'a.v' is used before it is set
