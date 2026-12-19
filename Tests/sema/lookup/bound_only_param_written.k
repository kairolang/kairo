// A generic parameter that only another parameter's bound mentions is not
// deduced from the arguments; it is written, and then the call runs.
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s

import std::io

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
    var w = take<S, i64>(s)
    io::println(f"{w}")
    // CHECK: 7
    return 0
}
