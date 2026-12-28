// An interface nested in a type or a body is an error at its name, and the
// uses of it below report nothing.

class Outer {
    pub interface InClass { fn f(const self) -> bool }
}

struct Plain {
    var x: i32
    interface InStruct { fn f(const self) -> bool }
}

union Bits {
    var x: i32
    interface InUnion { fn f(const self) -> bool }
}

interface Shape {
    fn area(const self) -> i32
    interface InInterface { fn f(const self) -> bool }
}

class <T> Generic {
    class Deeper {
        interface InDeeper { fn f(const self) -> bool }
    }
}

class Chosen {
    eval if true {
        interface InEvalIf { fn f(const self) -> bool }
    }
}

class Methods {
    pub fn run(self) {
        interface InMethod { fn f(const self) -> bool }
    }

    pub fn op + (self, const o: Methods) -> i32 {
        interface InOp { fn f(const self) -> bool }
        return 0
    }
}

class Uses impl Outer::InClass {
    pub fn f(const self) -> bool { return true }
}

fn <T impl Outer::InClass> call(v: T) -> bool { return v.f() }

fn body() {
    interface InFunction { fn f(const self) -> bool }

    class Local impl InFunction {
        pub fn f(const self) -> bool { return true }

        interface InLocalClass { fn f(const self) -> bool }
    }
}

fn main() -> i32 {
    var g = fn () {
        interface InLambda { fn f(const self) -> bool }
    }

    g()
    body()
    if call(Uses()) { return 0 }

    return 1
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// RUN: { %kairo %s -o %t.exe 2>&1 || true; } | %FileCheck %s
// CHECK-NOT: {{error|internal}}
// CHECK: interface_nested.k:5:19: error [SC504E]: an interface cannot be nested in a class
// CHECK: interface_nested.k:10:15: error [SC504E]: an interface cannot be nested in a struct
// CHECK: interface_nested.k:15:15: error [SC504E]: an interface cannot be nested in a union
// CHECK: interface_nested.k:20:15: error [SC504E]: an interface cannot be nested in an interface
// CHECK: interface_nested.k:25:19: error [SC504E]: an interface cannot be nested in a class
// CHECK: interface_nested.k:31:19: error [SC504E]: an interface cannot be nested in a class
// CHECK: interface_nested.k:37:19: error [SC504E]: an interface cannot be nested in a function
// CHECK: interface_nested.k:41:19: error [SC504E]: an interface cannot be nested in a function
// CHECK: interface_nested.k:53:15: error [SC504E]: an interface cannot be nested in a function
// CHECK: interface_nested.k:58:19: error [SC504E]: an interface cannot be nested in a class
// CHECK: interface_nested.k:64:19: error [SC504E]: an interface cannot be nested in a function
// CHECK-NOT: {{error|internal compiler error|Internal Compiler Error}}
