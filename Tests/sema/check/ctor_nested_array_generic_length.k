// An array field is initialized in its constructor from a list of its
// elements, so every dimension of an array of arrays needs a length the
// pattern knows: an inner length that is a generic parameter is SC116E.

class <eval N: usize> Inner {
    pub var a: [[i32; N]; 2]
    pub fn Inner(self, const src: [[i32; N]; 2]) {
        self.a = src
    }
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: ctor_nested_array_generic_length.k:8:{{[0-9]+}}: error [SC116E]: initializing an array field whose length is a generic parameter in its constructor is not yet supported
