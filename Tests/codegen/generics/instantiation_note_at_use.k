// A backend error in a generic body carries the note "in instantiation of
// ... requested here" for the instance that failed. The note is at the use
// that needs the instance, and never at the generic's own declaration, for
// a function, for a method of a generic record, and for an instance only
// another generic's body reaches (the use that started the chain).

fn <T> narrow(x: T) -> i32 {
    eval assert 4 > sizeof T, "too wide"
    return 0
}

class <T> Cell {
    pub var v: T

    fn Cell(self, v: T) {
        self.v = v
    }

    fn check(const self) -> i32 {
        eval assert 8 > sizeof T, "cell too wide"
        return 0
    }
}

fn <T> inner(x: T) -> i32 {
    eval assert 2 > sizeof T, "inner too wide"
    return 0
}

fn <T> outer(x: T) -> i32 {
    return inner(x)
}

fn main() -> i32 {
    var a = narrow(1 as i8)
    var b = narrow(2 as i64)
    var c = Cell<i64>(3)
    var d = outer(4 as i16)
    return a + b + c.check() + d
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: { %kairo %s -o %t.exe 2>&1 || true; } | %FileCheck %s --check-prefix=FN
// RUN: { %kairo %s -o %t.exe 2>&1 || true; } | %FileCheck %s --check-prefix=METHOD
// RUN: { %kairo %s -o %t.exe 2>&1 || true; } | %FileCheck %s --check-prefix=CHAIN
// FN: instantiation_note_at_use.k:8:{{[0-9]+}}: error [CL001E]: static assertion failed{{.*}}: too wide
// FN-NEXT: instantiation_note_at_use.k:36:{{[0-9]+}}: note [I900N]: in instantiation of function template specialization '{{.*}}narrow<long{{( long)?}}>' requested here
// METHOD: instantiation_note_at_use.k:20:{{[0-9]+}}: error [CL001E]: static assertion failed{{.*}}: cell too wide
// METHOD-NEXT: instantiation_note_at_use.k:37:{{[0-9]+}}: note [I900N]: in instantiation of member function '{{.*}}Cell<long{{( long)?}}>::check' requested here
// CHAIN: instantiation_note_at_use.k:26:{{[0-9]+}}: error [CL001E]: static assertion failed{{.*}}: inner too wide
// CHAIN-NEXT: instantiation_note_at_use.k:38:{{[0-9]+}}: note [I900N]: in instantiation of function template specialization '{{.*}}inner<short>' requested here
