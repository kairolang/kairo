// `T` is one argument's type only in the body of an `eval for` over the pack it
// types, also as the argument of a pack parameter. Outside it, in a loop over
// another pack and in a function the body declares, a variable's `T` is the
// whole list, which is no variable's type: SC203E.
class <...E> Seq { pub var n: i32 }

class <...T> Two {
    pub fn Two(self) { }
    pub fn <...U> run(self, ...args: U) {
        eval for a in args {
            var ok: U = a
            var other: T = a
        }
    }
}

fn <...T> after(...args: T) {
    eval for a in args { var ok: T = a }
    var late: T
}

fn <...T> whole(...args: T) {
    eval for a in args {
        var s: Seq<T> = Seq<T> { n: 1 }
        var p: *Seq<T...>? = &null
    }
    var out: Seq<T>
}

fn <...T> inner(...args: T) {
    eval for a in args {
        fn help(x: i32) { var y: T }
    }
}

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: pack_element_type_name.k:12:24: error [SC203E]: 'T' is a type pack and stands for several types; a variable cannot have it as its type
// CHECK: pack_element_type_name.k:19:15: error [SC203E]:
// CHECK: pack_element_type_name.k:27:18: error [SC203E]:
// CHECK: pack_element_type_name.k:32:12: error [SC116E]:
// CHECK: pack_element_type_name.k:32:34: error [SC203E]:
