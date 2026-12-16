// A closure written `-> !` never returns (closures.mdx, Modifiers), the same
// as a function: a body that can reach its end is SC105E, a `return` with a
// value is SC049E, and `panic` on it is SC214E. A body that ends in a call to
// a `-> !` function or in an endless loop is fine.

struct E { var code: i32 }

fn quit() -> ! { while true { } }

fn main() -> i32 {
    var falls   = fn () -> ! { }
    var branch  = fn (x: i32) -> ! { if x > 0 { quit() } }
    var returns = fn () -> ! { return 1 }
    var panics  = fn () panic(E) -> ! { panic E { code: 1 } }
    var ends    = fn () -> ! { quit() }
    var loops   = fn () -> ! { while true { } }
    var by_expr = fn () -> ! = quit()
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: closure_noreturn.k:11:32: error [SC105E]: this closure is declared to never return, but control can reach the end of its body
// CHECK-NEXT: closure_noreturn.k:11:19: note [SC105N]: declared '-> !' here; end the body with a 'panic', a call to another '-> !' function, or an infinite loop
// CHECK: closure_noreturn.k:12:58: error [SC105E]: this closure is declared to never return, but control can reach the end of its body
// CHECK-NEXT: closure_noreturn.k:12:19: note [SC105N]: declared '-> !' here; end the body with a 'panic', a call to another '-> !' function, or an infinite loop
// CHECK: closure_noreturn.k:13:32: error [SC049E]: a function returning '!' cannot return
// CHECK: closure_noreturn.k:14:25: error [SC214E]: a closure cannot be both 'panic' and '-> !': a panic returns its error, and '!' never returns
// CHECK-NEXT: fix-it:"{{.*}}closure_noreturn.k":{14:25-14:33}:""
// CHECK-NEXT: closure_noreturn.k:14:19: note [SC214N]: the closure is here
