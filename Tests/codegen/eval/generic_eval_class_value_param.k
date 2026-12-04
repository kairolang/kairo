// A generic eval class's instance as the type of a generic value parameter
// (`<eval C: Cfg<i32>>`): the class template is defined before the
// template whose parameter it types is declared, as C++ needs that class
// complete there. `W<Cfg<i32>(4)>::get()` and `W<Cfg<i32>(2)>::get()` are
// two different lengths. An instance that takes a partial specialization
// (`Pcfg<*i32>`) needs that partial defined first too, or the primary
// would be chosen for it at V's declaration.

class <T> Cfg {
    pub var n: usize
    eval fn Cfg(self, n: usize) {
        self.n = n
    }
}

class <eval C: Cfg<i32>> W {
    eval static fn get() -> usize {
        return C.n
    }
}

class <T> Pcfg {
    pub var n: usize
    eval fn Pcfg(self, n: usize) {
        self.n = n + 100
    }
}

class <P> Pcfg<*P> {
    pub var n: usize
    eval fn Pcfg(self, n: usize) {
        self.n = n
    }
}

class <eval C: Pcfg<*i32>> V {
    eval static fn get() -> usize {
        return C.n
    }
}

fn main() -> i32 {
    var a: [i32; W<Cfg<i32>(4)>::get()]   = [1, 2, 3, 4]
    var b: [i32; W<Cfg<i32>(2)>::get()]   = [1, 2]
    var c: [i32; V<Pcfg<*i32>(3)>::get()] = [1, 2, 3]
    return a[3] + b[1] + c[2] - 9
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe

// REQUIRES: clang
