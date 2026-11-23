// An `eval if` in an interface or extension body cannot declare a
// variable: neither body holds one, so a taken branch's `var` is SC231E
// rather than a declaration nothing reads. An interface, like a class, has
// one member list in every file, so its `eval if` cannot ask what the file
// declares (SC342E).

interface WithVar {
    fn f(self) -> i32
    eval if true {
        var x: i32
    }
}

class Box { var v: i32 = 3 }

extend Box {
    eval if true {
        var w: i32
    }
}

interface Asks {
    fn f(self) -> i32
    eval if __builtin_is_declared<Foo>() {
        fn g(self) -> i32
    }
}

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: eval_if_interface_var.k:10:13: error [SC231E]: 'x' is a variable in an 'eval if' of an interface body, which declares functions and types only
// CHECK: eval_if_interface_var.k:18:13: error [SC231E]: 'w' is a variable in an 'eval if' of an extension body, which declares functions and types only
// CHECK: eval_if_interface_var.k:24:13: error [SC342E]: '__builtin_is_declared' cannot be used here: the members of a type are the same in every file, so they cannot depend on what a file declares; put them in an extension
