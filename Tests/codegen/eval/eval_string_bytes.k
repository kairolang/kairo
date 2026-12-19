// An eval context reads a string's bytes through data(): the first byte,
// the last, and the NUL a compile-time string carries after its length.
// Each value is the one the same read gives at run time.

eval fn first(s: string) -> u8 {
    return s.data()[0]
}

eval fn last(s: string) -> u8 {
    return s.data()[s.size() - 1]
}

eval fn after(s: string) -> u8 {
    return s.data()[s.size()]
}

eval F = first("Kairo")
eval L = last("Kairo")
eval Z = after("Kairo")

fn main() -> i32 {
    var rt = "Kairo"
    if F != 75 || F != rt.data()[0] { // 'K'
        return 1
    }

    if L != 111 || L != rt.data()[4] { // 'o'
        return 2
    }

    if Z != 0 {
        return 3
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
