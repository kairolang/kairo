// A partial specialization's generic parameter that its pattern never names
// binds against no argument list, so the partial would never be selected.
// Each such parameter is an error at its declaration, with a note at the
// pattern: a value parameter, a pack, a parameter beside one named only
// inside another argument, and a pattern that names a concrete type. The
// partials that name every parameter, directly or nested, are accepted.

class U { }

struct <T, eval N: usize> Arr { var x: T }

struct <T, eval N: usize> Arr<*T, 4> { var y: T }
// CHECK: partial_spec_undeducible_shapes.k:[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: partial specialization of 'Arr' never names its generic parameter 'N' in its pattern, so 'N' cannot be deduced
// CHECK-NEXT: partial_spec_undeducible_shapes.k:[[@LINE-2]]:31: note [SC001N]: the pattern binds no argument to 'N'; this partial specialization would never be selected

struct <T, eval N: usize> Arr<**T, N> { var z: T }

struct <...R> Tup { }

struct <T, ...R> Tup<*T> { }
// CHECK: partial_spec_undeducible_shapes.k:[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: partial specialization of 'Tup' never names its generic parameter 'R' in its pattern, so 'R' cannot be deduced
// CHECK-NEXT: partial_spec_undeducible_shapes.k:[[@LINE-2]]:22: note [SC001N]: the pattern binds no argument to 'R'; this partial specialization would never be selected

struct <T, ...R> Tup<**T, R...> { }

struct <T> Box { }

struct <T, V> Box<Box<V>> { }
// CHECK: partial_spec_undeducible_shapes.k:[[@LINE-1]]:9: error [SC001E]: partial specialization of 'Box' never names its generic parameter 'T' in its pattern, so 'T' cannot be deduced
// CHECK-NEXT: partial_spec_undeducible_shapes.k:[[@LINE-2]]:19: note [SC001N]: the pattern binds no argument to 'T'; this partial specialization would never be selected

struct <V> Box<*Box<V>> { }

class <X> Trio { }

class <A, B, C> Trio<*B> { }
// CHECK: partial_spec_undeducible_shapes.k:[[@LINE-1]]:8: error [SC001E]: partial specialization of 'Trio' never names its generic parameter 'A' in its pattern, so 'A' cannot be deduced
// CHECK-NEXT: partial_spec_undeducible_shapes.k:[[@LINE-2]]:22: note [SC001N]: the pattern binds no argument to 'A'; this partial specialization would never be selected
// CHECK: partial_spec_undeducible_shapes.k:[[@LINE-3]]:14: error [SC001E]: partial specialization of 'Trio' never names its generic parameter 'C' in its pattern, so 'C' cannot be deduced
// CHECK-NEXT: partial_spec_undeducible_shapes.k:[[@LINE-4]]:22: note [SC001N]: the pattern binds no argument to 'C'; this partial specialization would never be selected

class <T> Holder { }

class <T> Holder<*U> { }
// CHECK: partial_spec_undeducible_shapes.k:[[@LINE-1]]:8: error [SC001E]: partial specialization of 'Holder' never names its generic parameter 'T' in its pattern, so 'T' cannot be deduced
// CHECK-NEXT: partial_spec_undeducible_shapes.k:[[@LINE-2]]:18: note [SC001N]: the pattern binds no argument to 'T'; this partial specialization would never be selected

fn main() {
    var a: Arr<**i32, 3>
    var t: Tup<**i8, i16, i32>
    var b: Box<*Box<u8>>
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
