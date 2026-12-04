class <T> Outer {
    class Inner {
        static fn sz() -> i32 {
            return 4
        }
    }

    fn f(self) -> i32 {
        return Self::Inner::sz()
    }

    static fn g() -> i32 {
        return Self::Inner::sz() * 2
    }
}

fn main() -> i32 {
    var o = Outer<i32>()
    return o.f() + Outer<u8>::g() // 4 + 8
}

// A static member of a nested record named through Self inside the generic
// record's body, from a method and from a static fn.

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: error

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 12
