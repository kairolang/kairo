// What a construction infers is checked as a written list is: an inferred
// argument that fails the class's bound is the same error at the
// construction, and a parameter no argument deduces is named, through an
// alias too. Braces with no field to deduce from read as an empty list.

interface Show {
    fn show(const self) -> i32
}

class <T impl Show> Shown {
    pub var v: T

    pub fn Shown(self, v: T) {
        self.v = v
    }
}

class <T> Stack {
    pub var n: i32

    pub fn Stack(self) {
        self.n = 0
    }
}

type <T> St = Stack<T>

struct <T> Bx {
    pub var v: T
}

fn main() -> i32 {
    var s = Shown(4)
    var t = St()
    var b = Bx {}
    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } > %t.out
// RUN: %FileCheck %s --input-file=%t.out --implicit-check-not="error ["
// CHECK-DAG: generic_ctor_infer_spellings_errors.k:33:13: error [SC162E]: 'i32' does not conform to 'Show': no member 'show' with the requirement's signature
// CHECK-DAG: generic_ctor_infer_spellings_errors.k:34:13: error [SC063E]: no matching overload for call to 'St'
// CHECK-DAG: note [I900N]: candidate not viable: could not deduce 'T' of 'St' from the arguments; write it, 'St<...>'
// CHECK-DAG: generic_ctor_infer_spellings_errors.k:35:13: error [R032E]: 'Bx' requires at least 1 generic argument(s), but 0 were given
