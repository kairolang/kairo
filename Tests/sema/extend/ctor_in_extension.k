// An extension adds no constructor (extends.mdx): a method an extension
// declares named after the type it extends is an error, with a note at the
// type. That holds for an enum too. A constructor in the type's body and a
// static factory function in an extension are fine.

priv struct S { var a: i32 }

extend S {
    fn S(self) { self.a = 7 }
}

extend S {
    static fn make(a: i32) -> S { return S { a: a } }

    fn get(const self) -> i32 { return self.a }
}

priv class C {
    pub var a: i32 = 0

    pub fn C(self) { self.a = 1 }
}

extend C {
    fn C(self, x: i32) { self.a = x }
}

priv class <T> G {
    pub var v: i32 = 0
}

extend <T> G<T> {
    fn G(self, x: i32) { self.v = x }
}

priv enum E { A, B }

extend E {
    fn E(self) { }
}

fn main() -> i32 {
    var c = C()
    return S::make(1).get() + c.a
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: ctor_in_extension.k:9:{{[0-9]+}}: error [SC376E]: a constructor of 'S' cannot be declared in an extension; an extension adds no constructors
// CHECK-NEXT: ctor_in_extension.k:6:{{[0-9]+}}: note [I900N]: declare the constructor in the body of 'S', or give the extension a static factory function
// CHECK: ctor_in_extension.k:25:{{[0-9]+}}: error [SC376E]: a constructor of 'C' cannot be declared in an extension; an extension adds no constructors
// CHECK-NEXT: ctor_in_extension.k:18:{{[0-9]+}}: note [I900N]: declare the constructor in the body of 'C', or give the extension a static factory function
// CHECK: ctor_in_extension.k:33:{{[0-9]+}}: error [SC376E]: a constructor of 'G' cannot be declared in an extension; an extension adds no constructors
// CHECK-NEXT: ctor_in_extension.k:28:{{[0-9]+}}: note [I900N]: declare the constructor in the body of 'G', or give the extension a static factory function
// CHECK: ctor_in_extension.k:39:{{[0-9]+}}: error [SC376E]: a constructor of 'E' cannot be declared in an extension; an extension adds no constructors
// CHECK-NEXT: ctor_in_extension.k:36:{{[0-9]+}}: note [I900N]: 'E' is declared here; give the extension a static factory function instead
