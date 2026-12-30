// `@unwind(never)` written in an alias of a `fn` type stays with an `ffi "c"`
// function's parameter and result, which are raw.

type Quiet = @unwind(never) fn(i32) -> i32
type Outer = Quiet

ffi "c" fn hand(f: Outer) -> Quiet {
    return f
}

fn take(raw: unsafe fn(i32) -> i32) {
    var back = hand(raw)
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: unwind_fn_alias_param.k:12:{{[0-9]+}}: error [SC063E]: no matching overload for call to 'hand'
// CHECK: note [I900N]: candidate not viable: {{.*}} to parameter 'f' of type '@unwind(never) unsafe fn (i32) -> i32'
