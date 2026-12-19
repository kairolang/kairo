// A `requires` clause that tests the `sizeof` of a type whose layout Sema
// does not know where the partial is chosen is still an error at the
// instance's first written mention, and the note says what is not known: a
// generic instance that is not zero-sized and a class with a base. A zero-sized
// instance is known (partial_spec_requires_size_ok.k), and so is a plain record.

struct Guard { }
struct <T> Box { var v: T }
class Base { var a: i32 }
class Derived derives Base { var b: i32 }

struct <T> Pick { var tag: u8 }
struct <T> Pick<T> requires sizeof T == 0 { var tag: u8; var extra: u8 }

fn main() -> i32 {
    var a = Pick<Box<i32>> { tag: 1 }
    var b = Pick<Derived> { tag: 1 }
    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not=error
// CHECK: partial_spec_requires_size_errors.k:16:13: error [SC158E]: cannot decide whether a partial specialization of 'Pick' applies to these arguments
// CHECK-NEXT: partial_spec_requires_size_errors.k:13:1: note [SC158N]: its 'requires' clause reads the 'sizeof' or 'alignof' of a type whose layout is not known here: a C++ type, a generic instance that is not zero-sized, or a class with a base
// CHECK: partial_spec_requires_size_errors.k:17:13: error [SC158E]: cannot decide whether a partial specialization of 'Pick' applies to these arguments
// CHECK-NEXT: partial_spec_requires_size_errors.k:13:1: note [SC158N]: its 'requires' clause reads the 'sizeof' or 'alignof' of a type whose layout is not known here: a C++ type, a generic instance that is not zero-sized, or a class with a base
