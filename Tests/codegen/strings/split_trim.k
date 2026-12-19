// The std string methods the docs use (welcome.mdx; examples/http-
// server.mdx): `split` on a delimiter, `size()` on the parts, `trim()` and
// a range slice.

fn main() -> i32 {
    var input = "3, 4"
    var parts: [string] = []
    for p in input.split(",") { parts.push(p) }
    if parts.size() != 2 { return 1 }
    var y = parts[1].trim()
    var head = input[0..1]
    return (y.size() as i32) * 10 + (head.size() as i32)  // 1 * 10 + 1
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 11
