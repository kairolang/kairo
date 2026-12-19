// A generic record's field default that reads another field, as a non-generic
// record's can (classes.mdx, field defaults).

class <T> G {
    pub var a: i32 = 1
    pub var b: i32 = a + 1
}

fn main() -> i32 {
    var g = G<i64>()
    return g.a + g.b                            // 1 + 2
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 3
