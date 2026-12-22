// Two classes that each point at a class nested in the other: whatever the
// compiler answers, the definition order never indexes past its own plan.
//
// RUN: rm -f %t.exe
// RUN: { %kairo %s -o %t.exe 2>&1 || true; } | %FileCheck %s --allow-empty
//
// CHECK-NOT: out of bounds

class A {
    class Inner {
        var x: i32 = 1
    }

    var p: *B::Inner? = null
}

class B {
    class Inner {
        var x: i32 = 2
    }

    var q: *A::Inner? = null
}

fn main() -> i32 {
    var a = A()
    var b = B()
    return 0
}
