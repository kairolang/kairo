class <T> Outer {
    class <U> Gin {
        eval K: usize = sizeof(U)

        eval static fn sz() -> usize {
            return sizeof(T) + sizeof(U)
        }
    }

    class Inner {
        eval static fn sz() -> usize {
            return sizeof(T)
        }
    }
}

class <T = i32> Dflt {
    eval static fn sz() -> usize {
        return sizeof(T)
    }
}

type <V> OA = Outer<V>

fn main() -> i32 {
    var a: [i32; Outer<i32>::Gin::sz()]
    var b: [i32; Outer<i32>::Gin::K]
    var c: [i32; Outer::Inner::sz()]
    var d: [i32; OA::Inner::sz()]
    var e: [i32; Outer<i32>::Gin<i64>::sz()]
    var f: [i32; Dflt::sz()]
    return 0
}

// A generic record or alias named without its generic argument list on a
// computed value's path is refused (R032E), as in a type position
// (`var g: Outer<i32>::Gin`): a nested generic record before the member
// (lines 26 and 27), a generic record (line 28) or generic alias (line 29)
// at the head. `Outer<i32>::Gin<i64>::sz()` on line 30 is fine, and so is
// `Dflt::sz()` on line 31, whose one parameter has a default.

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } > %t.out
// RUN: %FileCheck %s --input-file=%t.out --implicit-check-not="error ["
// CHECK-DAG: nested_generic_path_no_list.k:26:{{[0-9]+}}: error [R032E]: 'Gin' requires at least 1 generic argument(s), but 0 were given
// CHECK-DAG: nested_generic_path_no_list.k:27:{{[0-9]+}}: error [R032E]: 'Gin' requires at least 1 generic argument(s), but 0 were given
// CHECK-DAG: nested_generic_path_no_list.k:28:{{[0-9]+}}: error [R032E]: 'Outer' requires at least 1 generic argument(s), but 0 were given
// CHECK-DAG: nested_generic_path_no_list.k:29:{{[0-9]+}}: error [R032E]: 'OA' requires at least 1 generic argument(s), but 0 were given

// Exactly those four: a second report of any of them fails here.
// RUN: %FileCheck %s --input-file=%t.out --check-prefix=COUNT
// COUNT-COUNT-4: error [
// COUNT-NOT: error [
