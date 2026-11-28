// The shorthand lint (SC226W) on the result of a checked downcast from a
// nullable pointer: `pa as *Dog?` is a nullable pointer, so an unannotated
// binding of it is warned, with the fix-it that writes `*d?`; the binding
// written with the shorthand is not.

class Animal { virtual fn kind(const self) -> i32 { return 0 } }
class Dog derives Animal { pub var bones: i32 = 7 }

fn warned(pa: *Animal?) -> i32 {
    var d = pa as *Dog?
    if d? { return d->bones }
    return 0
}

fn quiet(pa: *Animal?) -> i32 {
    var *e? = pa as *Dog?
    if e? { return e->bones }
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: shorthand_lint_cast_nullable.k:10:9: warning [SC226W]: 'd' is a nullable pointer; write '*d?' so it reads as one
// CHECK-NEXT: fix-it:{{.*}}:{10:9-10:9}:"*"
// CHECK-NEXT: fix-it:{{.*}}:{10:10-10:10}:"?"
// CHECK-NOT: {{warning|error}}
