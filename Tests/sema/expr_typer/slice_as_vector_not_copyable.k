// `s as [T]` copies every element, so it needs `T impl Copyable`: a slice
// of move-only elements, `[T;]` or `[const T;]`, is refused with the bound
// in the message and a note at the element type's declaration. A vector of
// other elements is no conversion at all. A slice still never becomes a
// vector implicitly.

class Token {
    pub var id: i32 = 0
    @move fn Token(self, other: Self) {
        self.id = other.id
    }
}

fn takes_vec(const xs: [i32]) -> usize {
    return xs.size()
}

fn moved(s: [Token;]) -> usize {
    var v = s as [Token]
    return v.size()
}

fn const_moved(s: [const Token;]) -> usize {
    var v = s as [Token]
    return v.size()
}

fn widened(s: [i32;]) -> usize {
    var v = s as [i64]
    return v.size()
}

fn implicit(s: [i32;]) -> usize {
    return takes_vec(s)
}

fn initialized(s: [i32;]) -> usize {
    var v: [i32] = s
    return v.size()
}

fn returned(s: [i32;]) -> [i32] {
    return s
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only -w 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not="error ["
// DIAG:      :19:13: error [SC153E]: 'as [Token]' on '[Token;]' needs 'Token impl Copyable', which its 'op as' requires
// DIAG-NEXT: :7:1: note [SC153N]: 'Token' is declared here and does not implement 'Copyable'
// DIAG:      :24:13: error [SC153E]: 'as [Token]' on '[const Token;]' needs 'Token impl Copyable', which its 'op as' requires
// DIAG-NEXT: :7:1: note [SC153N]: 'Token' is declared here and does not implement 'Copyable'
// DIAG:      :29:13: error [SC027E]: no conversion from '[i32;]' to '[i64]': a slice converts only to a vector of its own elements, '[i32]'
// DIAG-NOT:  fix-it
// DIAG:      :34:12: error [SC063E]: no matching overload for call to 'takes_vec'
// DIAG:      :38:20: error [SC028E]: cannot convert '[i32;]' to '[i32]'
// DIAG:      :43:12: error [SC028E]: cannot convert '[i32;]' to '[i32]'
