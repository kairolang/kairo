// Two conformances to one generic interface with a member of their own each: a
// call through the bound picks one by its type arguments, and the braces in that
// body are checked for the instance. A number the field of the specialization
// has no room for is refused at the call and is never cut to size.

struct <T> N { var a: i32 = 0; var b: i32 = 0 }
struct <T> N<*T> {
    var b: i32 = 0
    var a: i8  = 0
    fn N(self, n: i32) { }
}

interface <X> Put {
    fn <U> put(const self, u: U, x: X) -> i32
}

class <T> Box impl Put<i32>, Put<bool> {
    pub var g: i32 = 0
    pub fn <U> put(const self, u: U, x: i32) -> i32 {
        var p = N<T> { a: x, b: 2 }
        return p.a
    }

    pub fn <U> put(const self, u: U, x: bool) -> i32 {
        return 1
    }
}

fn <B impl Put<i32>> run(b: *const B) -> i32 {
    return b->put(1.5, 300)
}

fn main() -> i32 {
    var c = Box<*i32> { }
    return run(const &c)
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: { %kairo %s -o %t.exe --cache-dir %t.d 2>&1 || true; } | %FileCheck %s
// RUN: test ! -e %t.exe
// CHECK:      :35:12: error [SC028E]: field 'a' of 'N<*i32>' is a 'i8', and the braces give it a 'i32'
// CHECK-NEXT: :20:24: note [I900N]: the braces are written here
// CHECK-NEXT: :9:5: note [I900N]: 'a' is declared here
// CHECK-NEXT: :30:12: note [I900N]: in instantiation of 'put<f64>' required here
