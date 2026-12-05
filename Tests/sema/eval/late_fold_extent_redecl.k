// An out-of-line method whose parameter type reads a constant each branch of
// an undecided declaration-scope `eval if` declares: the parameter has no
// type until the late fold, which runs after out-of-line definitions are
// matched to their declarations. The definition matches none, and the note
// names the parameter that could not take part.
eval if sizeof usize >= 8 {
    eval W = 8
} else {
    eval W = 4
}

class Rec {
    pub var x: i32
    pub fn f(self, p: *[u8; W]) -> usize
}

fn Rec::f(self, p: *[u8; W]) -> usize {
    return 0
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="warning ["
// CHECK: late_fold_extent_redecl.k:17:1: error [R031E]: out-of-line definition of 'f' does not match any declaration in 'Rec'
// CHECK: late_fold_extent_redecl.k:17:{{[0-9]+}}: note [R001N]: this parameter's type reads an 'eval' constant that an 'eval if' not decided yet declares; it cannot take part in the match
