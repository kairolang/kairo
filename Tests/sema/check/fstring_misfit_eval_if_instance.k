// A generic that the taken branch of an `eval if` calls asks its hole's value for
// `Repr` as every instance does: a `repr` that is not `const`, or that may
// panic, is an error at the use that makes the outer instance.

class Mut {
    pub var n: i32 = 0

    pub fn repr(self) -> string {
        return "mut"
    }
}

class Err {
    pub var n: i32 = 0

    pub fn repr(const self) panic -> string {
        panic "no text"
    }
}

class Fits {
    pub var n: i32 = 0

    pub fn repr(const self) -> string {
        return "fits"
    }
}

fn <T> show(const x: T) -> string {
    return f"{x}"
}

fn <A, T> through(const a: A, const x: T) -> string {
    eval if __builtin_is_same<A, i32>() {
        return "i32"
    } else {
        return show(x)
    }
}

fn main() -> i32 {
    const a: [i32; 1] = [1]
    // CHECK-DAG: [[@LINE+1]]:{{[0-9]+}}: error [SC162E]: 'Mut' does not conform to 'Repr'
    through(a, Mut()) // discard
    // CHECK-DAG: [[@LINE+1]]:{{[0-9]+}}: error [SC208E]: 'Err' does not meet 'Repr' here
    through(a, Err())  // discard
    through(a, Fits()) // discard
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
