class <T> Outer {
    class Inner {
        static fn sz() -> i32 {
            return 3
        }
    }

    fn f(self) -> i32 {
        return Inner::sz()
    }
}

fn main() -> i32 {
    var o = Outer<i32>()
    return o.f() + Outer<i64>().f() // 3 + 3
}

// A static member of a record nested in a generic record, named by the bare
// nested name inside the generic record's body: the owner is the current
// instance there, so the call reaches the instance's member.

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: error

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 6
