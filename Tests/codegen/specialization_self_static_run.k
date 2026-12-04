class <T> Box {
    static fn sz() -> i32 {
        return 1
    }
}

class <> Box<i32> {
    static fn sz() -> i32 {
        return 4
    }

    fn g(self) -> i32 {
        return Self::sz() + 1
    }

    static fn h() -> i32 {
        return Self::sz() * 3
    }
}

fn main() -> i32 {
    var b = Box<i32>()
    return b.g() + Box<i32>::h() + Box<u8>::sz() // 5 + 12 + 1
}

// An explicit specialization's own static member named through Self inside
// its body: the specialization's, not the primary's.

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: error

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 18
