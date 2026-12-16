// A construction that infers a generic class's arguments names the
// parameter no argument deduces. A class that declares no constructor has
// nothing to deduce from, so its bare name reads as if `<>` were written.

class <T> Stack {
    pub var n: i32

    fn Stack(self) {
        self.n = 0
    }
}

class <T> Plain {
    pub var n: i32 = 0
}

class <T = i32> Dflt {
    pub var n: i32 = 0
}

fn main() -> i32 {
    var s = Stack()
    var p = Plain()
    var d = Dflt()
    var k = Stack<i32>()
    return k.n + d.n
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } > %t.out
// RUN: %FileCheck %s --input-file=%t.out --implicit-check-not="error ["
// CHECK-DAG: generic_ctor_infer_errors.k:22:13: error [SC063E]: no matching overload for call to 'Stack'
// CHECK-DAG: note [I900N]: candidate not viable: could not deduce 'T' of 'Stack' from the arguments; write it, 'Stack<...>'
// CHECK-DAG: generic_ctor_infer_errors.k:23:13: error [R032E]: 'Plain' requires at least 1 generic argument(s), but 0 were given
