class <T> Outer {
    class Inner {
        static fn sz() -> i32 {
            return 5
        }
    }

    fn f(self) -> i32 {
        return Outer<T>::Inner::sz()
    }
}

fn main() -> i32 {
    var o = Outer<i32>()
    return o.f() + Outer<i32>::Inner::sz() // 5 + 5
}

// A static member of a nested record named through the generic record with
// its own parameters written (Outer<T>::Inner) inside its body, beside the
// same member named through an instance outside it.

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: error

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 10
