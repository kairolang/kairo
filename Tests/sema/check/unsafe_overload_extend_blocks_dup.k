// Two unsafe methods with the same parameters in two `extend` blocks of
// one type are one backend member declared twice, as two safe ones are:
// only a safe and an unsafe pair is named apart.

class C {
    pub var v: i32 = 1
}

extend C {
    fn get(self) unsafe -> i32 { return self.v }
}

extend C {
    fn get(self) unsafe -> i32 { return self.v + 1 }
}

fn main() -> i32 {
    var c = C()
    return unsafe c.get()
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG
// DIAG:      unsafe_overload_extend_blocks_dup.k:14:5: error [R041E]: class member 'get' cannot be redeclared
// DIAG-NEXT: unsafe_overload_extend_blocks_dup.k:10:5: note [R041N]: previous declaration is here
// DIAG-NOT:  error
