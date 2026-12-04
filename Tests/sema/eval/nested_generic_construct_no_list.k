class <T> Outer {
    class <U> Gin {
        pub var n: usize
        eval fn Gin(self, n: U) {
            self.n = n as usize + sizeof(T)
        }
    }

    class <U = i8> Dg {
        pub var n: usize
        eval fn Dg(self, n: usize) {
            self.n = n + sizeof(T) + sizeof(U)
        }
    }

    eval static fn own(g: Self::Gin<i64>) -> usize {
        return g.n
    }

    fn inside() -> usize {
        var a: [i32; Self::own(Self::Gin(4 as i64))]
        return a.size()
    }
}

eval fn take(g: Outer<i32>::Gin<i64>) -> usize {
    return g.n
}

eval fn take_d(g: Outer<i32>::Dg<i8>) -> usize {
    return g.n
}

fn main() -> i32 {
    var a: [i32; take(Outer<i32>::Gin(4 as i64))]
    var b: [i32; take(Outer<i32>::Gin<i64>(4))]
    var c: [i32; take_d(Outer<i32>::Dg(4))]
    return 0
}

// A generic class nested in a generic one, built in a computed value through
// an instance of the outer class, is built with its generic arguments
// written: with no list it is R032E, as in a type position
// (`var g: Outer<i32>::Gin`), through a written instance (line 35) or
// through `Self` in the outer class (line 21). The backend cannot deduce a
// member template of an instance. `Outer<i32>::Gin<i64>(4)` on line 36 is
// fine, and so is `Outer<i32>::Dg(4)` on line 37, whose one parameter has a
// default.

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } > %t.out
// RUN: %FileCheck %s --input-file=%t.out --implicit-check-not="error ["
// CHECK-DAG: nested_generic_construct_no_list.k:21:{{[0-9]+}}: error [R032E]: 'Gin' requires at least 1 generic argument(s), but 0 were given
// CHECK-DAG: nested_generic_construct_no_list.k:35:{{[0-9]+}}: error [R032E]: 'Gin' requires at least 1 generic argument(s), but 0 were given

// Exactly those two: a second report of either fails here.
// RUN: %FileCheck %s --input-file=%t.out --check-prefix=COUNT
// COUNT-COUNT-2: error [
// COUNT-NOT: error [
