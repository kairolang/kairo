// RUN: %kfmt --stdout %s | diff -u %S/expected/final_extend.k -
// RUN: %kfmt --check %S/expected/final_extend.k
//
// `final` stays with the extend block it closes: the block lays out as any
// extend does, generic or not.

struct P { pub var x: i32 = 0 }
final extend P {
    pub fn one(const self) -> i32 {
        return 1
    }
}

class <T> G { pub var v: T }
final extend <T> G<T> {
    pub fn two(const self) -> i32 {
        return 2
    }
}
