// Two conformances to one generic interface with a member of their own each: a
// call through the bound picks one by its type arguments, and the braces in that
// body are checked for the instance. One of their values uses a temporary, and
// the specialization that serves keeps a field unset: a number its field has no
// room for is refused at the call and is never cut to size.

struct <T> N { var v: T; var n: i32 = 0; var a: i64 = 0 }
struct <T> N<*T> { var v: *T; var n: i32 = 0; var a: i32 = 0 }

interface <X> Maker {
    fn <U> m(const self, u: U, x: X, n: i64) -> i32
}

fn len(const s: string) -> i32 {
    return s.size() as i32
}

class <T> Ext impl Maker<i32>, Maker<bool> {
    pub var g: T
    fn Ext(self, g: T) {
        self.g = g
    }

    pub fn <U> m(const self, u: U, x: i32, n: i64) -> i32 {
        var p = N<T> { v: self.g, n: len(f"n{x}"), a: n }
        return p.n
    }

    pub fn <U> m(const self, u: U, x: bool, n: i64) -> i32 {
        return 1
    }
}

fn <B impl Maker<i32>> run(b: *const B) -> i32 {
    return b->m(1.5, 1, 5000000000)
}

fn main() -> i32 {
    var y: i32 = 3
    var e      = Ext<*i32>(&y)
    return run(const &e)
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: { %kairo %s -o %t.exe --cache-dir %t.d 2>&1 || true; } | %FileCheck %s
// RUN: test ! -e %t.exe
// CHECK:      :41:12: error [SC028E]: field 'a' of 'N<*i32>' is a 'i32', and the braces give it a 'i64'
// CHECK-NEXT: :25:52: note [I900N]: the braces are written here
// CHECK-NEXT: :8:47: note [I900N]: 'a' is declared here
// CHECK-NEXT: :35:12: note [I900N]: in instantiation of 'm<f64>' required here
