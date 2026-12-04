// `eval` members defined out of line: a static one and a method, each
// defined once as its class's member and usable in a constant.

// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe; test $? -eq 41

class C {
    pub var x: i32
    pub eval static fn sq(v: i32) -> i32
    pub eval fn two(self) -> i32
}

eval static fn C::sq(v: i32) -> i32 {
    return v * v
}

eval fn C::two(self) -> i32 {
    return 2
}

eval K: i32 = C::sq(4)

fn main() -> i32 {
    return K + C::sq(5)
}
