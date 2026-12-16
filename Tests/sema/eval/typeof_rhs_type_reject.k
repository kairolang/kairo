// A typeof comparison whose right side is written as a type is a compile-time
// bool like any other: a requires clause that does not hold refuses the call.

class <T> Box {
    var v: T
    fn Box(self, v: T) {
        self.v = v
    }

    fn pick(self) -> i32 requires typeof T == i32? {
        return 1
    }
}

fn main() -> i32 {
    return Box<i32>(1).pick()
}

// --- lit wiring ---

// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: error [SC153E]: 'pick' cannot be called on 'Box<i32>': its 'requires' clause does not hold
// CHECK-NOT: SC271E
// CHECK-NOT: SC094E
