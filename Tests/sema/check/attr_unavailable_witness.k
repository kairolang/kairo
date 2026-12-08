// An `@unavailable` member meets no interface requirement: a call through
// the requirement in a generic body would reach it without a use being
// seen, so the type does not conform (SC162E at its `impl`).

interface Sized {
    fn size(const self) -> i32
}

class Blob impl Sized {
    var n: i32 = 0

    @unavailable("no size on this target")
    pub fn size(const self) -> i32 { return self.n }
}

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="warning ["
// CHECK: attr_unavailable_witness.k:9:{{[0-9]+}}: error [SC162E]: 'Blob' declares 'impl Sized' but does not conform to it
