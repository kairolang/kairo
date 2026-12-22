// A named argument's literal is checked against its own parameter, and a
// construction that fits two candidates is ambiguous by name too.

class <T> Box {
    pub var v: T
    pub fn Box(self, v: T) {
        self.v = v
    }
}

fn small(n: i32, b: Box<u8>) { }

fn pick(b: Box<i64>) { }

fn pick(b: Box<f64>) { }

fn main() -> i32 {
    small(b: Box(300), n: 1)
    pick(b: Box(7))
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: generic_literal_expected_named_errors.k:18:{{[0-9]+}}: error [SC075E]
// CHECK: generic_literal_expected_named_errors.k:19:{{[0-9]+}}: error [SC064E]
