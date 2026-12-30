// A tuple's text takes width, fill and alignment only, as a struct's does. An element whose `repr()` does not fit
// `Repr` is the hole's error where the tuple is printed, alone, in a list and in a generic body

class Odd {
    var n: i32
    fn Odd(self, n: i32) {
        self.n = n
    }

    pub fn repr(const self) -> i32 {
        return self.n
    }
}

fn <T> text(const x: T) -> string {
    return f"{x}"
}

fn main() -> i32 {
    var t               = (3, "x")
    var a               = f"{t:.2}"
    var b               = f"{t:x}"
    var c               = f"{t:+}"
    var d               = f"{t:08}"
    var ok              = f"{t:_^20}"
    var o               = (1, Odd(2))
    var e               = f"{o}"
    var l: [(i32, Odd)] = [(1, Odd(3))]
    var g               = f"{l}"
    var h               = text(o)
    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK-DAG: tuple_text_errors.k:21:{{[0-9]+}}: error [SC036E]: {{.*}}the text of a tuple's elements takes width, fill and alignment only; precision does not apply
// CHECK-DAG: tuple_text_errors.k:22:{{[0-9]+}}: error [SC036E]:
// CHECK-DAG: tuple_text_errors.k:23:{{[0-9]+}}: error [SC036E]:
// CHECK-DAG: tuple_text_errors.k:24:{{[0-9]+}}: error [SC036E]:
// CHECK-NOT: tuple_text_errors.k:25:
// CHECK-DAG: tuple_text_errors.k:27:{{[0-9]+}}: error [SC162E]:
// CHECK-DAG: tuple_text_errors.k:29:{{[0-9]+}}: error [SC162E]:
// CHECK-DAG: tuple_text_errors.k:30:{{[0-9]+}}: error [SC162E]:
