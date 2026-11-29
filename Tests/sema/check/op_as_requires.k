// A record's `op as` with a `requires P impl I` clause converts only an
// instance whose argument meets it, as any member with such a clause is
// called only there: `x as T` on another instance is SC153E, naming the
// bound, with a note at the argument's declaration. An instance that meets
// the clause converts.

class Plain {
    pub var n: i32 = 3
}

class Token {
    pub var id: i32 = 0
    @move fn Token(self, other: Self) {
        self.id = other.id
    }
}

class <T> Wrap {
    pub var v: T

    pub fn op as (const self) -> i64 requires T impl Copyable {
        return 1
    }
}

fn good(const w: Wrap<Plain>) -> i64 {
    return w as i64
}

fn bad(const w: Wrap<Token>) -> i64 {
    return w as i64
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not="error ["
// DIAG:      :31:12: error [SC153E]: 'as i64' on 'Wrap<Token>' needs 'Token impl Copyable', which its 'op as' requires
// DIAG-NEXT: :11:1: note [SC153N]: 'Token' is declared here and does not implement 'Copyable'
