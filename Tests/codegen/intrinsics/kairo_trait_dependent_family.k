// Which type queries a generic body may ask for a T that depends on a generic
// parameter: C++ decides `__builtin_is_nullable` for each instance, so it is
// allowed; a safe and an unsafe pointer, a class, a struct, an ADT enum and a
// tuple look the same to C++, so Sema must answer them and a dependent T has
// no answer (SC233E).

fn <T> nullable() -> bool { return __builtin_is_nullable<T>() }
fn <T> safe_ptr() -> bool { return __builtin_is_safe_pointer<T>() }
fn <T> unsafe_ptr() -> bool { return __builtin_is_unsafe_pointer<T>() }
fn <T> adt() -> bool { return __builtin_is_adt_enum<T>() }
fn <T> klass() -> bool { return __builtin_is_class<T>() }
fn <T> strukt() -> bool { return __builtin_is_struct<T>() }
fn <T> tuple() -> bool { return __builtin_is_tuple<T>() }
fn <T> arity() -> usize { return __builtin_tuple_arity<T>() }

class <T> Holder {
    fn is_class(const self) -> bool { return __builtin_is_class<T>() }
    fn is_nullable(const self) -> bool { return __builtin_is_nullable<T>() }
}

// a concrete type in a generic body is answered at once, whatever the query
fn <T> concrete(const x: T) -> bool {
    return __builtin_is_class<Holder<i32>>() || __builtin_is_nullable<i32?>()
}

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not=error
// CHECK: kairo_trait_dependent_family.k:8:{{[0-9]+}}: error [SC233E]: '__builtin_is_safe_pointer' needs a concrete type; this one depends on a generic parameter
// CHECK: kairo_trait_dependent_family.k:9:{{[0-9]+}}: error [SC233E]: '__builtin_is_unsafe_pointer' needs a concrete type; this one depends on a generic parameter
// CHECK: kairo_trait_dependent_family.k:10:{{[0-9]+}}: error [SC233E]: '__builtin_is_adt_enum' needs a concrete type; this one depends on a generic parameter
// CHECK: kairo_trait_dependent_family.k:11:{{[0-9]+}}: error [SC233E]: '__builtin_is_class' needs a concrete type; this one depends on a generic parameter
// CHECK: kairo_trait_dependent_family.k:12:{{[0-9]+}}: error [SC233E]: '__builtin_is_struct' needs a concrete type; this one depends on a generic parameter
// CHECK: kairo_trait_dependent_family.k:13:{{[0-9]+}}: error [SC233E]: '__builtin_is_tuple' needs a concrete type; this one depends on a generic parameter
// CHECK: kairo_trait_dependent_family.k:14:{{[0-9]+}}: error [SC233E]: '__builtin_tuple_arity' needs a concrete type; this one depends on a generic parameter
// CHECK: kairo_trait_dependent_family.k:17:{{[0-9]+}}: error [SC233E]: '__builtin_is_class' needs a concrete type; this one depends on a generic parameter
