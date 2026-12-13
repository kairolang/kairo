// `op ()` has no arity rule of its own: a call with the wrong number of
// arguments is the overload resolver's error, never SC055E. `op []` keeps
// its one-operand rule.

class Two {
    fn Two(self) { }

    fn op () (const self, a: i32, b: i32) -> i32 {
        return a + b
    }
}

class Sub {
    fn Sub(self) { }

    fn op [] (const self, a: usize, b: usize) -> i32 { // two operands: SC055E
        return 0
    }
}

fn main() -> i32 {
    const t = Two()
    return t(1) + t(1, 2, 3)
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG
// DIAG: error [SC055E]: 'op []' takes exactly one operand besides the receiver, not 2
// DIAG-NOT: 'op ()' takes
// DIAG: error [SC021E]: missing argument for parameter 'b'
// DIAG: error [SC063E]: no matching overload for call to 'op ()'
// DIAG: candidate not viable: expects 2 argument(s), 3 given
