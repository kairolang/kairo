// The element a constructor builds is the one its index names in its type:
// 255u8 + 1u8 is 0.

class Part {
    pub var n: i32

    fn Part(self, n: i32) {
        self.n = n
    }
}

class Whole {
    pub var parts: [Part; 2]

    fn Whole(self) {
        self.parts[0] = Part(1)
        self.parts[(((255u8 + 1u8) as u32) >> 8) as usize] = Part(2)
    }
}

fn main() -> i32 {
    var w = Whole()
    return w.parts[0].n
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK-DAG: error [SC173E]: array field 'parts' is built element by element, but element 1 is not initialized
// CHECK-DAG: error [SC176E]: element 0 of 'parts' may already be initialized here
