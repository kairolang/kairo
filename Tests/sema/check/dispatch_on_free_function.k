// `virtual` and `override` name a vtable slot, and only a method in a class
// body has one. On a function that is not a method either keyword is an
// error, with a fix-it removing it. `static` on a free function is not
// diagnosed. A class method keeps both keywords, and so does its
// out-of-line definition. An extension method gets the same fix-it.

virtual fn h() -> i32 { return 1 }

override fn k() -> i32 { return 2 }

static fn s() -> i32 { return 3 }

priv class Base {
    virtual fn f(self) -> i32 { return 1 }
}

priv class Derived derives Base {
    override fn f(self) -> i32 { return 2 }
}

priv class Later derives Base {
    override fn f(self) -> i32
}

override fn Later::f(self) -> i32 { return 5 }

extend Derived {
    virtual fn g(self) -> i32 { return 3 }
}

fn main() -> i32 { return h() + k() + s() }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: dispatch_on_free_function.k:7:{{[0-9]+}}: error [SC375E]: 'h' cannot be 'virtual': a function that is not a method is never virtual and overrides nothing
// CHECK-NEXT: dispatch_on_free_function.k:7:1: note [I900N]: 'virtual' has no effect here
// CHECK-NEXT: fix-it:"{{.*}}dispatch_on_free_function.k":{7:1-7:8}:""
// CHECK: dispatch_on_free_function.k:9:{{[0-9]+}}: error [SC375E]: 'k' cannot be 'override': a function that is not a method is never virtual and overrides nothing
// CHECK-NEXT: dispatch_on_free_function.k:9:1: note [I900N]: 'override' has no effect here
// CHECK-NEXT: fix-it:"{{.*}}dispatch_on_free_function.k":{9:1-9:9}:""
// CHECK: dispatch_on_free_function.k:28:{{[0-9]+}}: error [SC375E]: 'g' cannot be 'virtual': a method declared in an extension is never virtual and overrides nothing
// CHECK-NEXT: dispatch_on_free_function.k:17:{{[0-9]+}}: note [I900N]: declare 'g' in the body of 'Derived' to make it 'virtual'
// CHECK-NEXT: dispatch_on_free_function.k:28:5: note [I900N]: 'virtual' has no effect here
// CHECK-NEXT: fix-it:"{{.*}}dispatch_on_free_function.k":{28:5-28:12}:""
