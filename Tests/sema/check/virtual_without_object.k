// `virtual` and `override` belong to a method an object dispatches: not to a
// constructor, a method with no `self` or a method of an interface, which are
// SC375E with a fix-it that removes the keyword. An `override` there is that
// error alone, not one for a missing base method too. A `virtual interface`
// marks its methods by its own keyword, and a destructor may be virtual.

class Shape {
    var a: i32
    virtual fn Shape(self) { self.a = 0 }
    // CHECK: virtual_without_object.k:[[@LINE-1]]:5: error [SC375E]: 'Shape' cannot be 'virtual': a constructor is never virtual and overrides nothing
    // CHECK: virtual_without_object.k:[[@LINE-2]]:5: note [I900N]: 'virtual' has no effect here
    // CHECK: fix-it:"{{.*}}":{[[@LINE-3]]:5-[[@LINE-3]]:12}:""
    override fn Shape(self, a: i32) { self.a = a }
    // CHECK: virtual_without_object.k:[[@LINE-1]]:5: error [SC375E]: 'Shape' cannot be 'override': a constructor is never virtual and overrides nothing

    virtual fn made() -> i32 { return 1 }
    // CHECK: virtual_without_object.k:[[@LINE-1]]:5: error [SC375E]: 'made' cannot be 'virtual': a method with no 'self' is never virtual and overrides nothing
    override fn kept() -> i32 { return 1 }
    // CHECK: virtual_without_object.k:[[@LINE-1]]:5: error [SC375E]: 'kept' cannot be 'override': a method with no 'self' is never virtual and overrides nothing

    static virtual fn first() -> i32 { return 1 }
    // CHECK: virtual_without_object.k:[[@LINE-1]]:5: error [SC375E]: 'first' cannot be 'virtual': a method with no 'self' is never virtual and overrides nothing
    // CHECK: fix-it:"{{.*}}":{[[@LINE-2]]:12-[[@LINE-2]]:19}:""
    virtual static fn second() -> i32 { return 1 }
    // CHECK: virtual_without_object.k:[[@LINE-1]]:5: error [SC375E]: 'second' cannot be 'virtual': a method with no 'self' is never virtual and overrides nothing
    // CHECK: fix-it:"{{.*}}":{[[@LINE-2]]:5-[[@LINE-2]]:12}:""

    virtual fn area(const self) -> i32 { return self.a }
    static fn count() -> i32 { return 1 }
    virtual fn op finally(self) { }
    @copy fn Shape(self, const other: Self) = default
}

interface Named {
    virtual fn name(const self) -> i32
    // CHECK: virtual_without_object.k:[[@LINE-1]]:5: error [SC375E]: 'name' cannot be 'virtual': a method of an interface is never virtual and overrides nothing
    override fn size(const self) -> i32
    // CHECK: virtual_without_object.k:[[@LINE-1]]:5: error [SC375E]: 'size' cannot be 'override': a method of an interface is never virtual and overrides nothing
    fn plain(const self) -> i32
}

virtual interface Drawn {
    fn draw(const self) -> i32
}

class Square derives Shape {
    fn Square(self) { self.a = 2 }
    override fn area(const self) -> i32 { return self.a * self.a }
}

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
