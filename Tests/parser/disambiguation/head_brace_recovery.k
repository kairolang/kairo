// A half-typed head and a stray label in a body keep their errors where they
// are, and nothing after them is swallowed: the braces are an initializer only
// when more of the head follows their `}`.

struct P { pub var a: i32 }

fn half(c: bool) -> i32 {
    if P { a: 1, b:
    return 1
}

fn stray(c: bool) -> i32 {
    if c {
        lbl: 1
    }
    return 0
}

fn later() -> i32 { return 1 + }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: head_brace_recovery.k:7:25: error [S057E]: expected '}' to close block
// CHECK-NEXT: head_brace_recovery.k:8:12: error [S059E]: a label may only be applied to a loop
// CHECK-NEXT: head_brace_recovery.k:8:16: error [S052E]: expected expression, found ','
// CHECK-NEXT: head_brace_recovery.k:8:18: error [S059E]: a label may only be applied to a loop
// CHECK-NEXT: head_brace_recovery.k:14:9: error [S059E]: a label may only be applied to a loop
// CHECK-NEXT: head_brace_recovery.k:19:32: error [S052E]: expected expression, found '}'
