// A non-const member operator of a C++ class template used through a const
// object whose type depends on a Kairo type parameter: when every candidate
// the primary template declares is non-const, the operator is SC063E at the
// generic definition, as on a concrete object, instead of a C++ error in the
// full build. A derived `!=` reports through the `==` it comes from.
ffi "c++" import "inputs/const_dependent_operator.h"

fn <T> eq_param(const a: Plain<T>, const b: Plain<T>) -> bool {
    return a == b
}

fn <T> eq_mixed(const a: Plain<T>, b: Plain<T>) -> bool {
    return a == b
}

fn <T> ne_param(const a: Plain<T>, const b: Plain<T>) -> bool {
    return a != b
}

fn <T> add_param(const a: Sum<T>, b: Sum<T>) -> Sum<T> {
    return a + b
}

class <T> Holder {
    var v: Plain<T>

    fn same(const self, o: Holder<T>) -> bool {
        return self.v == o.v
    }
}

fn main() -> i32 {
    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK:      cxx_const_dependent_operator_rejected.k:9:12: error [SC063E]: no matching overload for call to 'op =='
// CHECK-NEXT: const_dependent_operator.h:5:5: note [I900N]: candidate not viable: 'op ==' is not const; it cannot be called on a const object
// CHECK:      cxx_const_dependent_operator_rejected.k:13:12: error [SC063E]: no matching overload for call to 'op =='
// CHECK-NEXT: const_dependent_operator.h:5:5: note [I900N]: candidate not viable: 'op ==' is not const; it cannot be called on a const object
// CHECK:      cxx_const_dependent_operator_rejected.k:17:12: error [SC063E]: no matching overload for call to 'op =='
// CHECK-NEXT: const_dependent_operator.h:5:5: note [I900N]: candidate not viable: 'op ==' is not const; it cannot be called on a const object
// CHECK:      cxx_const_dependent_operator_rejected.k:21:12: error [SC063E]: no matching overload for call to 'op +'
// CHECK-NEXT: const_dependent_operator.h:10:5: note [I900N]: candidate not viable: 'op +' is not const; it cannot be called on a const object
// CHECK:      cxx_const_dependent_operator_rejected.k:28:16: error [SC063E]: no matching overload for call to 'op =='
// CHECK-NEXT: const_dependent_operator.h:5:5: note [I900N]: candidate not viable: 'op ==' is not const; it cannot be called on a const object
// CHECK-NOT:  error
