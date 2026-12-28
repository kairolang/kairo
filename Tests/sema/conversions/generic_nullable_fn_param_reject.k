// A parameter `(fn(..) -> T)?` converts an argument once `T` is written: a
// function of another signature is refused at the call. `T` is not deduced
// through the `?`, so a call that writes no type argument is refused too.

fn text(x: string) -> i32 {
    return 0
}

fn twice(x: i32) -> i32 {
    return x * 2
}

fn <T> run(f: (fn(i32) -> T)?) -> i32 {
    return 0
}

fn main() -> i32 {
    var a = run<i32>(text)
    var b = run(twice)
    return a + b
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not=": error"
// CHECK: :18:13: error [SC063E]: no matching overload for call to 'run'
// CHECK: note [I900N]: candidate not viable: cannot convert argument of type 'unsafe fn (string) -> i32' to parameter 'f' of type '(fn (i32) -> i32)?'
// CHECK: :19:13: error [SC063E]: no matching overload for call to 'run'
// CHECK: note [I900N]: candidate not viable: cannot convert argument of type 'unsafe fn (i32) -> i32' to parameter 'f' of type '(fn (i32) -> T)?'
