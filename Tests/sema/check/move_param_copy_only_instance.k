// A generic's `@move x: T` takes whatever T it is given, so its declaration is
// accepted and each instance decides (functions-parameter-modes.mdx, `@move`
// is checked): an instance whose T is a copy-only class (a written `@copy`
// constructor, so no move) is SC001E at its use, with a note at the generic
// and one at the class. A move-only class, a class with no written transfer
// constructor, a primitive and a generic never instantiated are accepted.

class Cp {
    pub var id: i32 = 0
    fn Cp(self, id: i32) { self.id = id }
    @copy fn Cp(self, const other: Self) { self.id = other.id }
}

class Mv {
    pub var id: i32 = 0
    fn Mv(self, id: i32) { self.id = id }
    @move fn Mv(self, other: Self) { self.id = other.id; other.id = 0 }
}

struct Plain {
    var a: i32 = 1
}

fn <T> sink(@move x: T) -> i32 { return 0 }

fn <T> never_used(@move x: T) -> i32 { return 0 }

fn <U> forward(@move x: U) -> i32 { return sink(x) }

fn direct_copy_only() -> i32 {
    var a = Cp(1)
    return sink(a)
}

fn through_forward() -> i32 {
    var b = Cp(2)
    return forward(b)
}

fn accepted() -> i32 {
    var m = Mv(3)
    var p = Plain()
    return sink(m) + sink(p) + sink(4)
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: move_param_copy_only_instance.k:32:{{[0-9]+}}: error [SC001E]: in 'sink<Cp>', parameter 'x' cannot be '@move': 'Cp' is copy-only and has no move
// CHECK-DAG: move_param_copy_only_instance.k:24:8: note [I900N]: 'sink' takes a 'Cp' by '@move', so every type it is instantiated with must be movable
// CHECK-DAG: move_param_copy_only_instance.k:8:1: note [I900N]: 'Cp' declares '@copy' and no '@move' constructor
// CHECK-DAG: move_param_copy_only_instance.k:37:{{[0-9]+}}: error [SC001E]: in 'forward<Cp>', parameter 'x' cannot be '@move': 'Cp' is copy-only and has no move
