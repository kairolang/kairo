// Struct destructuring by field name (variables.mdx, Destructuring;
// structures.mdx): `var {r, g, b} = color` binds each field by its name.

struct Color {
    pub var r: u8
    pub var g: u8
    pub var b: u8
}

fn main() -> i32 {
    var color = Color { r: 25, g: 12, b: 3 }
    var {r, g, b} = color
    return (r as i32) + (g as i32) + (b as i32)  // 40
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 40
