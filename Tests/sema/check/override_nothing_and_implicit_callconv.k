// `override` needs a base virtual of that name and parameter count: with
// none, there is no slot to replace. A method that matches a base virtual
// without the keyword still overrides it, so it joins the override set's
// calling-convention rule (SC135E). A base the class cannot read (a type
// parameter) leaves an unmatched `override` to the instance.

priv class Base {
    virtual fn f(self) -> i32 { return 1 }

    @preserve_most
    virtual fn tick(self) { }

    virtual fn op finally(self) { }
}

priv class Derived derives Base {
    override fn g(self) -> i32 { return 2 }

    override fn f(self, x: i32) -> i32 { return x }

    fn tick(self) { }

    override fn op finally(self) { }
}

priv class Lone {
    override fn f(self) -> i32 { return 3 }
}

priv class Grand derives Derived {
    override fn f(self) -> i32 { return 4 }

    @preserve_most
    fn tick(self) { }
}

priv class <T> Generic {
    virtual fn v(self, t: T) -> i32 { return 5 }
}

priv class OfGeneric derives Generic<i32> {
    override fn v(self, t: i32) -> i32 { return t }
}

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only --target=x86_64-linux-gnu 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: override_nothing_and_implicit_callconv.k:17:{{[0-9]+}}: error [SC001E]: 'g' is marked 'override' but overrides nothing: no base of 'Derived' declares a 'virtual' method 'g' taking 0 parameters
// CHECK-DAG: override_nothing_and_implicit_callconv.k:19:{{[0-9]+}}: error [SC001E]: 'f' is marked 'override' but overrides nothing: no base of 'Derived' declares a 'virtual' method 'f' taking 1 parameter
// CHECK-DAG: override_nothing_and_implicit_callconv.k:21:{{[0-9]+}}: error [SC135E]: 'tick' has the default calling convention, but the method it overrides has '@preserve_most'
// CHECK-DAG: override_nothing_and_implicit_callconv.k:27:{{[0-9]+}}: error [SC001E]: 'f' is marked 'override' but overrides nothing: no base of 'Lone' declares a 'virtual' method 'f' taking 0 parameters
