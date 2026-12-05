// A closure whose inferred return type fails (its expression body, or a
// returned value of its block, is reported) is reported itself, not inferred
// void: its calls are poisoned and the body's error is the only one. A
// closure that returns nothing is still void, and storing its call is SC047E.

fn apply(f: fn() -> i32) -> i32 { return f(); }

fn main() -> i32 {
    var c = fn () { return 1 + "u"; };
    var r = c();
    var e = fn () = 1 + "u";
    var r2 = e();
    var m = fn (b: bool) { if b { return 2; } return 1 + "u"; };
    var r3: string = m(true);
    var a = apply(fn () { return 1 + "u"; });
    var k = fn () { return 3; };
    var r4: i32 = k();
    var v = fn () { };
    var r5 = v();
    return 0;
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not="error [" --implicit-check-not="warning ["

// DIAG: closure_errored_return_poisoned.k:9:28: error [SC066E]: no operator '+' for operands 'i32' and 'string'
// DIAG: closure_errored_return_poisoned.k:11:21: error [SC066E]: no operator '+' for operands 'i32' and 'string'
// DIAG: closure_errored_return_poisoned.k:13:54: error [SC066E]: no operator '+' for operands 'i32' and 'string'
// DIAG: closure_errored_return_poisoned.k:15:34: error [SC066E]: no operator '+' for operands 'i32' and 'string'
// DIAG: closure_errored_return_poisoned.k:19:5: error [SC047E]: 'r5' is initialized with an expression of type 'void'
