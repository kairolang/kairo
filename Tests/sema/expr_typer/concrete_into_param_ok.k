// The forms concrete_into_param.k does not refuse: a constructor
// requirement called as `A(b)`, values that are already the parameter's
// (`*A` into `*A`, `*A` into `*A?`), a parameter a `requires` clause equates
// with `i32`, and a `: type` parameter, whose instances still decide.

interface FromI32 {
    fn FromI32(self, v: i32)
}

class Box impl FromI32 {
    pub var v: i32 = 0

    fn Box(self, v: i32) {
        self.v = v
    }
}

fn <A impl FromI32> make(b: i32) -> A {
    return A(b)
}

fn <A> keep(x: *A) -> *A {
    var y: *A = x
    return y
}

fn <A> maybe(x: *A) -> *A? {
    return x
}

fn <A> as_i32(b: i32) -> A requires __builtin_is_same<A, i32>() {
    return b
}

fn <T: type> duck(b: i32) -> T {
    return b
}

fn main() -> i32 {
    var bx      = make<Box>(4)
    var n:  i32 = 1
    var *p      = keep<i32>(&n)
    var *q?     = maybe<i32>(&n)
    if q == &null {
        return 100
    }

    return bx.v + *p + as_i32<i32>(2) + duck<i32>(0)
}

// RUN: %kairo -fduck-generics %s --type-check-only
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo -fduck-generics %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 7
