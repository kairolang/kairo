// A field a struct value argument leaves out has the default its declaration
// gives it, or that of its type, and the struct may be another module's, whose
// defaults are lowered already.
import lib

struct Own {
    var n: i32
    var f: f64
    var v: [i32; 3]
}
class <eval V: Own> Local {
    fn Local(self) { }
    fn get(const self) -> i32 { return V.n + V.f as i32 + V.v[2] }
}

fn same(const a: lib::At<lib::P { x: 3, y: 0.5, on: true, z: 0, inner: lib::Inner { a: 2, b: [5, 6] } }>) -> i32 {
    return a.sum()
}

fn main() -> i32 {
    var a = lib::At<lib::P { x: 4 }>()                             // 4 + 2 + 0 + 2 + 6 + 100
    var r = a.sum() - 100                                          // 14
    r += same(lib::At<lib::P { }>()) - 100                         // 13
    r += lib::At<lib::P { on: false, z: 9 }>().sum()               // 3 + 2 + 9 + 2 + 6
    r += Local<Own { }>().get()                                    // 0
    r += Local<Own { v: [0, 0, 7] }>().get()                       // 7
    return r                                                       // 56
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo -w %s -o %t.exe
// RUN: %t.exe; test $? -eq 56
