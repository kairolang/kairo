// A generic eval class's instance as the type of a value parameter, read
// at run time and through eval bindings. `W` is written before `Cfg`, so
// the class template has to be defined before W's template declaration
// even though the source order is the other way round. The argument is an
// eval constructor call (`W<Cfg<i32>(4)>`) or an eval binding (`W<FOUR>`).

import std::io::println

class <eval C: Cfg<i32>> W {
    eval static fn get() -> i32 {
        return C.n
    }

    fn run(const self) -> i32 {
        return C.n
    }
}

class <T> Cfg {
    pub var n: i32
    eval fn Cfg(self, n: i32) {
        self.n = n
    }
}

eval FOUR = Cfg<i32>(4)

fn main() -> i32 {
    var  a = W<Cfg<i32>(4)>()
    var  b = W<FOUR>()
    eval K = W<Cfg<i32>(5)>::get()
    eval J = W<FOUR>::get()
    println(f"{a.run()} {b.run()} {K} {J}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK: 4 4 5 4

// REQUIRES: clang
