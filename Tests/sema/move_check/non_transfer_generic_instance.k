// Every type parameter may be moved (generics.mdx, Implicit capabilities),
// so an instance of a generic function that takes or returns its T by value
// at a NON_TRANSFER type is an error at its use, SC051E with the type's
// reason, as moving such a value is in a concrete body; the build never
// reaches a deleted constructor in the instance. A `@move` parameter's
// argument is refused at the call alone.

class Pin {
    pub var n: i32 = 0
    fn Pin(self) { }
    @copy
    fn Pin(self, const other: Self) = delete
    @move
    fn Pin(self, other: Self) = delete
}

class NoMove {
    pub var n: i32 = 0
    fn NoMove(self) { }
    @move
    fn NoMove(self, other: Self) = delete
}

fn <T> id(x: T) -> T {
    return x
}

fn <T> sink(x: T) -> i32 {
    return 0
}

fn <T> pass_on(@move x: T) -> T {
    return x
}

fn main() -> i32 {
    var a = id(Pin())
    var s = sink(NoMove())
    var w = Pin()
    var r = pass_on(w)
    return a.n + s + id(5)
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: non_transfer_generic_instance.k:37:{{[0-9]+}}: error [SC051E]: in 'id<Pin>', cannot move a value of type 'Pin': its move constructor is deleted
// CHECK-DAG: non_transfer_generic_instance.k:24:8: note [I900N]: every type parameter may be moved, and 'id' takes or returns a 'Pin' by value
// CHECK-DAG: non_transfer_generic_instance.k:14:5: note [I900N]: the move constructor is deleted here
// CHECK-DAG: non_transfer_generic_instance.k:38:{{[0-9]+}}: error [SC051E]: in 'sink<NoMove>', cannot move a value of type 'NoMove': its move constructor is deleted
// CHECK-DAG: non_transfer_generic_instance.k:40:21: error [SC051E]: cannot move a value of type 'Pin': its move constructor is deleted
