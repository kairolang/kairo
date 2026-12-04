// A loop over an array whose length is an eval expression or call over a
// generic value parameter (`[i32; N + 1]`, `[i32; grow(N)]`) is still
// SC116E, worded as a length that depends on a generic parameter; a bare
// `[i32; N]` keeps the wording that names a generic value parameter.

eval fn grow(n: usize) -> usize {
    return n * 2
}

class <eval N: usize> W {
    pub var items: [i32; N + 1]
    pub var more:  [i32; grow(N)]

    fn sum(self) -> i32 {
        var s = 0
        for x in self.items {
            s += x
        }

        for y in self.more {
            s += y
        }

        return s
    }
}

fn main() -> i32 {
    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="warning ["
// CHECK-DAG: value_generic_loop_computed_extent.k:16:18: error [SC116E]: iterating an array whose length depends on a generic parameter is not yet supported
// CHECK-DAG: value_generic_loop_computed_extent.k:20:18: error [SC116E]: iterating an array whose length depends on a generic parameter is not yet supported
