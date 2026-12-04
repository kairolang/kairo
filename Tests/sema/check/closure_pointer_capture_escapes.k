// A closure that captures a local or a by-value parameter by pointer
// (`|*x|`, `|const *x|`, `|*|`) dangles once it outlives it (closures.mdx,
// Tether and Lifetime Safety). It is an error where it escapes: returned,
// directly, through a local or through a constructor that keeps it; stored
// to a static, through `self`, to an `@inout` parameter, or to a variable
// declared outside the captured local's block; or handed to a function
// that stores it in a static. Notes at the capture and the declaration.

var kept: fn() -> i32 = fn () -> i32 { return 0 }

fn keep(f: fn() -> i32) {
    kept = f
}

class Holder {
    pub var f: fn() -> i32 = fn () -> i32 { return 0 }
    fn Holder(self, f: fn() -> i32) {
        self.f = f
    }

    fn set(self) {
        var x = 1
        self.f = fn ()|*x| -> i32 { return *x }
    }
}

fn ret_named() -> fn() -> i32 {
    var x = 42
    return fn ()|*x| -> i32 { return *x }
}

fn ret_const() -> fn() -> i32 {
    var x = 42
    return fn ()|const *x| -> i32 { return *x }
}

fn ret_all() -> fn() -> i32 {
    var a = 1
    var b = 2
    return fn ()|*| -> i32 { return *a + *b }
}

fn ret_param(p: i32) -> fn() -> i32 {
    return fn ()|*p| -> i32 { return *p }
}

fn ret_held() -> fn() -> i32 {
    var x = 3
    var f = fn ()|*x| -> i32 { return *x }
    return f
}

fn ret_holder() -> Holder {
    var x = 4
    return Holder(fn ()|*x| -> i32 { return *x })
}

fn into_static() {
    var x = 5
    kept = fn ()|*x| -> i32 { return *x }
}

fn into_inout(@inout out: fn() -> i32) {
    var x = 6
    out = fn ()|*x| -> i32 { return *x }
}

fn into_outer() -> i32 {
    var f = fn () -> i32 { return 0 }
    {
        var y = 7
        f = fn ()|*y| -> i32 { return *y }
    }

    return f()
}

fn into_callee() {
    var x = 8
    keep(fn ()|*x| -> i32 { return *x })
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: closure_pointer_capture_escapes.k:23:18: error [SC001E]: a closure that captures 'x' by pointer is stored through the parameter 'self', which outlives 'x', but 'x' is destroyed at the end of its block
// CHECK-NEXT: closure_pointer_capture_escapes.k:23:24: note [I900N]: 'x' is captured by pointer here
// CHECK-NEXT: closure_pointer_capture_escapes.k:22:13: note [I900N]: 'x' is declared here
// CHECK: closure_pointer_capture_escapes.k:29:12: error [SC001E]: a closure that captures 'x' by pointer is returned from the function, but 'x' is destroyed at the end of its block
// CHECK-NEXT: closure_pointer_capture_escapes.k:29:18: note [I900N]: 'x' is captured by pointer here
// CHECK-NEXT: closure_pointer_capture_escapes.k:28:9: note [I900N]: 'x' is declared here
// CHECK: closure_pointer_capture_escapes.k:34:12: error [SC001E]: a closure that captures 'x' by pointer is returned from the function, but 'x' is destroyed at the end of its block
// CHECK-NEXT: closure_pointer_capture_escapes.k:34:18: note [I900N]: 'x' is captured by pointer here
// CHECK-NEXT: closure_pointer_capture_escapes.k:33:9: note [I900N]: 'x' is declared here
// CHECK: closure_pointer_capture_escapes.k:40:12: error [SC001E]: a closure that captures 'a' by pointer is returned from the function, but 'a' is destroyed at the end of its block
// CHECK-NEXT: closure_pointer_capture_escapes.k:40:38: note [I900N]: 'a' is captured by pointer here
// CHECK-NEXT: closure_pointer_capture_escapes.k:38:9: note [I900N]: 'a' is declared here
// CHECK: closure_pointer_capture_escapes.k:44:12: error [SC001E]: a closure that captures 'p' by pointer is returned from the function, but 'p' is destroyed when the function returns
// CHECK-NEXT: closure_pointer_capture_escapes.k:44:18: note [I900N]: 'p' is captured by pointer here
// CHECK-NEXT: closure_pointer_capture_escapes.k:43:14: note [I900N]: 'p' is declared here
// CHECK: closure_pointer_capture_escapes.k:50:12: error [SC001E]: a closure that captures 'x' by pointer is returned from the function, but 'x' is destroyed at the end of its block
// CHECK-NEXT: closure_pointer_capture_escapes.k:49:19: note [I900N]: 'x' is captured by pointer here
// CHECK-NEXT: closure_pointer_capture_escapes.k:48:9: note [I900N]: 'x' is declared here
// CHECK: closure_pointer_capture_escapes.k:55:12: error [SC001E]: a 'Holder' that borrows 'x' is returned from the function, but 'x' is destroyed at the end of its block
// CHECK-NEXT: closure_pointer_capture_escapes.k:55:25: note [I900N]: the 'Holder' borrows 'x' here
// CHECK: closure_pointer_capture_escapes.k:60:12: error [SC001E]: a closure that captures 'x' by pointer is stored to the static variable 'kept', but 'x' is destroyed at the end of its block
// CHECK-NEXT: closure_pointer_capture_escapes.k:60:18: note [I900N]: 'x' is captured by pointer here
// CHECK-NEXT: closure_pointer_capture_escapes.k:59:9: note [I900N]: 'x' is declared here
// CHECK: closure_pointer_capture_escapes.k:65:11: error [SC001E]: a closure that captures 'x' by pointer is stored to the parameter 'out', which outlives 'x', but 'x' is destroyed at the end of its block
// CHECK-NEXT: closure_pointer_capture_escapes.k:65:17: note [I900N]: 'x' is captured by pointer here
// CHECK-NEXT: closure_pointer_capture_escapes.k:64:9: note [I900N]: 'x' is declared here
// CHECK: closure_pointer_capture_escapes.k:72:13: error [SC001E]: a closure that captures 'y' by pointer is stored to 'f', which is declared outside the block of 'y', but 'y' is destroyed at the end of its block
// CHECK-NEXT: closure_pointer_capture_escapes.k:72:19: note [I900N]: 'y' is captured by pointer here
// CHECK-NEXT: closure_pointer_capture_escapes.k:71:13: note [I900N]: 'y' is declared here
// CHECK: closure_pointer_capture_escapes.k:80:10: error [SC001E]: a closure that captures 'x' by pointer is stored by 'keep' past the call, but 'x' is destroyed at the end of its block
// CHECK-NEXT: closure_pointer_capture_escapes.k:80:16: note [I900N]: 'x' is captured by pointer here
// CHECK-NEXT: closure_pointer_capture_escapes.k:79:9: note [I900N]: 'x' is declared here
