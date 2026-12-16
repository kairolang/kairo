class <T> Outer {
    class <U> Gin {
        pub var n: usize
        eval fn Gin(self, n: U) {
            self.n = sizeof(U) + sizeof(T)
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
// an instance of the outer class, infers its generic arguments as any
// construction does: through a written instance (line 35) and through
// `Self` in the outer class (line 21), `Gin(4 as i64)` is a Gin<i64>.
// `Outer<i32>::Gin<i64>(4)` on line 36 is written out, and
// `Outer<i32>::Dg(4)` on line 37 takes the default of its one parameter.

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo %s --type-check-only > %t.out 2>&1
// RUN: %FileCheck %s --input-file=%t.out --check-prefix=COUNT --allow-empty
// COUNT-NOT: error [
