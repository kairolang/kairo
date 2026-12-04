class <T> Outer {
    class <U> Gin {
        pub var v: U

        fn Gin(self, v: U) {
            self.v = v
        }
    }

    static fn mk() -> i64 {
        var g = Self::Gin<i64>(4)
        return g.v
    }

    fn twice(self) -> i64 {
        var g = Self::Gin<i64>(7)
        return g.v * 2
    }
}

fn main() -> i32 {
    var o = Outer<i32>()
    return (Outer<i32>::mk() + o.twice()) as i32 // 4 + 14
}

// A generic record nested in a generic record, constructed at an instance of
// its own inside the outer record's body (a static fn and a method): the
// nested instance belongs to each instance of the outer record, which
// instantiates it where it is used.

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: error

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 18
