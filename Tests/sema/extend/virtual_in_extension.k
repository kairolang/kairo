// A method an extension declares is never virtual and overrides nothing
// (extends.mdx): `virtual` or `override` on one is an error, with a note at
// the extended type. A class's body is where a virtual method belongs; a
// struct has none.

priv class Base {
    virtual fn f(self) -> i32 { return 1 }
}

priv class Derived derives Base { }

extend Derived {
    override fn f(self) -> i32 { return 2 }

    virtual fn g(self) -> i32 { return 3 }

    fn h(self) -> i32 { return 4 }
}

priv struct S { var a: i32 }

extend S {
    virtual fn k(self) -> i32 { return self.a }
}

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: virtual_in_extension.k:13:{{[0-9]+}}: error [SC001E]: 'f' cannot be 'override': a method declared in an extension is never virtual and overrides nothing
// CHECK-NEXT: virtual_in_extension.k:10:{{[0-9]+}}: note [I900N]: declare 'f' in the body of 'Derived' to make it 'override'
// CHECK: virtual_in_extension.k:15:{{[0-9]+}}: error [SC001E]: 'g' cannot be 'virtual': a method declared in an extension is never virtual and overrides nothing
// CHECK-NEXT: virtual_in_extension.k:10:{{[0-9]+}}: note [I900N]: declare 'g' in the body of 'Derived' to make it 'virtual'
// CHECK: virtual_in_extension.k:23:{{[0-9]+}}: error [SC001E]: 'k' cannot be 'virtual': a method declared in an extension is never virtual and overrides nothing
// CHECK-NEXT: virtual_in_extension.k:20:{{[0-9]+}}: note [I900N]: 'S' is declared here; it has no virtual methods
