// Where an instance of a generic class is made, each of its methods is judged
// at its arguments, called or not: braces a method writes that do not build the
// specialization serving the instance are an error, and so is a list literal of
// another length. A method whose `requires` clause is false there is not a
// method of the instance, and is not judged. A method of a generic extension is
// judged where it is used.

struct <T> F { var a: i32 = 0; var b: i32 = 0 }
struct <T> F<*T> { var a: i32 = 0; var z: i32 = 0 }

class <T> Uncalled {
    fn Uncalled(self) { }
    fn make(self) -> F<T> {
        return F<T> { a: 1, b: 2 }
    }
}

class <T> Dropped {
    fn Dropped(self) { }
    fn make(self) -> F<T> requires sizeof T == 4 {
        return F<T> { a: 1, b: 2 }
    }

    fn four(self) -> i32 requires sizeof T == 4 {
        var a: [i32; sizeof T] = [1, 2, 3, 4]
        return a[0]
    }
}

class <T, eval N: usize> Ext {
    fn Ext(self) { }
}

extend <T, eval N: usize> Ext<T, N> {
    fn make(self) -> F<T> {
        return F<T> { a: 1, b: 2 }
    }
}

fn main() -> i32 {
    var d = Dropped<*i32>()
    var i = Ext<i32, 2>()
    i.make()
    var u = Uncalled<*i32>()
    var e = Ext<*i32, 3>()
    e.make()
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK-NOT: error
// CHECK: k:44:13: error [SC040E]: 'F<*i32>' has no field named 'b'
// CHECK-NOT: error
// CHECK: k:46:{{[0-9]+}}: error [SC040E]: 'F<*i32>' has no field named 'b'
// CHECK-NOT: error
