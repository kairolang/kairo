// A '*T' whose pointee is a type parameter does not cast down to a concrete
// class with the asserting form, with a bound or without one: no bound says
// that T is a base of the target. The checked form is accepted, and each
// instance checks it. Up to a class that the bound reaches needs no cast.

class Animal {
    virtual fn kind(self) -> i32 {
        return 0
    }
}

class Dog derives Animal { }

fn <T> no_bound(p: *T) -> *Dog {
    return p as *Dog
}

fn <T derives Animal> bound_above(p: *T) -> *Dog {
    return p as *Dog
}

fn <T derives Animal> checked(p: *T) -> *Dog? {
    return p as *Dog?
}

fn <T derives Dog> up(p: *T) -> *Animal {
    return p
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="warning ["
// CHECK: type_param_source_downcast_errors.k:15:12: error [SC091E]: pointer cast between unrelated types '*T' and '*Dog'; use 'as unsafe *' to reinterpret
// CHECK: type_param_source_downcast_errors.k:19:12: error [SC091E]: pointer cast between unrelated types '*T' and '*Dog'; use 'as unsafe *' to reinterpret
