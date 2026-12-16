// An out-of-line definition in a branch an `eval if` discards is gone with
// it: it matches no declaration, names no type and is no second definition
// of what the taken branch defines. The same for a condition decided before
// names are resolved and for one on a type fact, decided after types are.

ffi "c++" import "inputs/eval_if_out_of_line.h"

class Box {
    pub var n: i32 = 1
    pub fn get(self) -> i32
    pub fn late(self) -> i32
    pub fn chain(self, by: i32) -> i32
    pub inline fn quick(self) -> i32
}

class <T> Gen {
    pub var v: T
    pub fn read(self) -> i32
}

eval if defined!(NO_SUCH_MACRO) {
    fn ool_lib::f(x: i64) -> i32 = 9
    fn Box::get(self) -> i32 { return 9 }
    fn Box::get(self, extra: i32) -> i32 { return 9 }
    fn Box::gone(self) -> i32 { return 9 }
    fn NoSuchType::get(self) -> i32 { return 9 }
    module inner {
        class Held { pub fn a(self) -> i32 }
        fn Held::b(self) -> i32 { return 9 }
    }
} else {
    fn ool_lib::f(x: i32) -> i32 = x + 1
    fn Box::get(self) -> i32 { return self.n + 1 }
    module inner {
        pub class Held { pub fn a(self) -> i32 { return 3 } }
    }
}

eval if sizeof u64 == 4 {
    fn Box::late(self) -> i32 { return 9 }
    fn Box::late(self, extra: string) -> i32 { return 9 }
    fn Box::absent(self) -> i32 { return 9 }
    inline fn Box::quick(self) -> i32 { return 9 }
    fn <T> Gen<T>::read(self) -> i32 { return 9 }
} else {
    fn Box::late(self) -> i32 { return self.n + 3 }
    inline fn Box::quick(self) -> i32 { return self.n + 4 }
    fn <T> Gen<T>::read(self) -> i32 { return 6 }
}

eval if alignof u8 == 2 {
    fn Box::chain(self, by: i32) -> i32 { return 9 }
} else eval if sizeof u16 == 2 {
    eval if sizeof u8 == 1 {
        fn Box::chain(self, by: i32) -> i32 { return by * 2 }
    } else {
        fn Box::chain(self, by: string) -> i32 { return 9 }
    }
} else {
    fn Box::chain(self, by: i32) -> i32 { return 9 }
}

fn main() -> i32 {
    var b = Box()
    var h = inner::Held()
    var g = Gen<i32>{v: 0}
    // 2 + 2 + 3 + 4 + 5 + 14 + 6
    return ool_lib::f(1) + b.get() + h.a() + b.late() + b.quick() + b.chain(7) + g.read()
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe; test $? -eq 36
