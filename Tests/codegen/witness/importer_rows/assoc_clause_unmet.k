// An associated type that does not meet the clause is an error at the use, once.

import self::rows::*

class Blobs {
    fn Blobs(self) { }
}

extend Blobs impl Source {
    type Item = bool
    fn next(self) -> bool? {
        return null
    }
}

fn main() -> i32 {
    var d = Drainer<Blobs>(Blobs())
    return drain(Blobs())
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK-COUNT-2: assoc_clause_unmet.k:{{17:13|18:12}}: error [SC162E]: 'bool' does not conform to 'Score': no member 'score' with the requirement's signature
// CHECK-NOT: error
