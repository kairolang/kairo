// R051E for a member reached through a parameter whose only bound is one
// side of `||` in the `requires` clause: the note points at that bound,
// which grants the body nothing (only a conjunct does).

interface Named {
    fn name(const self) -> i32
}

interface Other {
    fn other(const self) -> i32
}

fn <T> member(x: T) -> i32 requires T impl Named || T impl Other {
    return x.name()
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not="error ["
// DIAG: {{.*}}requires_or_bound_member_note.k:14:14: error [R051E]: 'T' has no members, so 'name' cannot be resolved
// DIAG-NEXT: {{.*}}requires_or_bound_member_note.k:13:37: note [R051N]: this bound of 'T' is one side of '||', so the body cannot rely on it; only a conjunct of the 'requires' clause bounds 'T'
