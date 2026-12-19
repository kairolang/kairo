// The value walk reads a string literal's size, is_empty and bytes (what
// s.size(), s.is_empty() and s.data()[i] give an eval fn), so an array length
// and a generic value argument may be computed from one. The byte after the
// last is the NUL a compile-time string carries.

eval fn len_of(s: string) -> usize {
    return s.size()
}

eval fn nth(s: string, i: usize) -> usize {
    return s.data()[i] as usize
}

eval fn parity(s: string) -> usize {
    if s.is_empty() {
        return 1
    }

    return 2
}

eval fn sum_bytes(s: string) -> usize {
    var t: usize = 0
    for var i: usize = 0; i < s.size(); ++i {
        t += s.data()[i] as usize
    }

    return t
}

eval fn nul(s: string) -> usize {
    return s.data()[s.size()] as usize + 3
}

fn main() -> i32 {
    var a: [u8; len_of("hello")]       = [1, 2, 3, 4, 5]
    var b: [u8; nth("AB", 1) - 60]     = [0, 0, 0, 0, 0, 0] // 'B' is 66
    var c: [u8; parity("")]            = [1]
    var d: [u8; parity("x")]           = [1, 2]
    var e: [u8; sum_bytes("ab") - 190] = [1, 2, 3, 4, 5]    // 97 + 98 = 195
    var f: [u8; nul("zz")]             = [1, 2, 3]
    if a.size() != 5 || b.size() != 6 || c.size() != 1 || d.size() != 2 {
        return 1
    }

    if e.size() != 5 || f.size() != 3 {
        return 2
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
