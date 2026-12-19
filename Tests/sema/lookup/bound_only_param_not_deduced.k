// Deduction matches a parameter's type as written, so a parameter that only
// another parameter's bound mentions is reported, and the note says to write it.
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s

interface <U> To {
    fn get(self) -> U
}

struct S {
    var n: i64
}

extend S impl To<i64> {
    fn get(self) -> i64 {
        return self.n
    }
}

fn <T impl To<U>, U> take(x: T) -> U {
    return x.get()
}

fn main() -> i32 {
    var s = S{n: 7}
    var r = take(s)
    // CHECK: [[@LINE-1]]:13: error [SC063E]: no matching overload for call to 'take'
    // CHECK: note [I900N]: candidate not viable: could not deduce every generic parameter from the arguments; 'U' is not deduced, write it, 'take<...>'
    return 0
}
