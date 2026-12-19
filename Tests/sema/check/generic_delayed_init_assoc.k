// The same rule for an associated type of a parameter: `var n: T::Node` with
// no initializer, where no bound of `Node` declares a constructor taking no
// arguments, is delayed initialization, judged once in the generic body.

interface Bare {
    type Node
    fn first(const self) -> i32
}

class Cell {
    pub var n: i32 = 0
}

class Holder impl Bare {
    type Node = Cell

    fn first(const self) -> i32 {
        return 1
    }
}

fn <T impl Bare> assoc_never(y: T) -> i32 {
    var n: T::Node
    return 1
}

fn <T impl Bare> assoc_read_first(y: T) -> T::Node {
    var n: T::Node
    return n
}

fn <T impl Bare> assoc_set_then_read(y: T, v: T::Node) -> T::Node {
    var n: T::Node
    n = v
    return n
}

fn <T impl Bare> assoc_branchy(y: T, v: T::Node, c: bool) -> T::Node {
    var n: T::Node
    if c {
        n = v
    }

    return n
}

fn main() -> i32 {
    var a = assoc_never(Holder())
    var b = assoc_never<Holder>(Holder())
    var c = assoc_read_first(Holder())
    var d = assoc_read_first<Holder>(Holder())
    var e = assoc_set_then_read(Holder(), Cell())
    var f = assoc_set_then_read<Holder>(Holder(), Cell())
    var g = assoc_branchy(Holder(), Cell(), true)
    var h = assoc_branchy<Holder>(Holder(), Cell(), true)
    return a + b + c.n + d.n + e.n + f.n + g.n + h.n
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="warning ["
// CHECK: generic_delayed_init_assoc.k:23:9: warning [SC001W]: 'n' is declared without an initializer, and nothing assigns or uses it
// CHECK: generic_delayed_init_assoc.k:29:12: error [SC179E]: 'n' is used before it is initialized
// CHECK: generic_delayed_init_assoc.k:28:9: note [SC179N]: 'n' is declared here without an initializer, and no bound of 'T::Node' declares a constructor taking no arguments, so it has no default
// CHECK: generic_delayed_init_assoc.k:44:12: error [SC179E]: 'n' is used before it is initialized
// CHECK: generic_delayed_init_assoc.k:39:9: note [SC179N]: 'n' is declared here without an initializer, and no bound of 'T::Node' declares a constructor taking no arguments, so it has no default
