// Forms whose operand is no construction keep their error with an
// `unsafe` prefix on it: one prefix only, written directly on the
// construction. `unsafe (T(x))` is as `@create (T(x))`, no construction.
// A member access after the construction is the operand's, prefix or not.

class Plain {
    pub var v: i32 = 0
    pub fn Plain(self, x: i32) {
        self.v = x
    }
}

fn main() -> i32 {
    var x: i32 = 1
    var *a = @create unsafe unsafe Plain(1)
    var *b = @create unsafe (Plain(2))
    var *c = @create unsafe x
    var p  = @alloc unsafe Plain
    var *d = @create unsafe Plain(3).v
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="warning ["
// CHECK: unsafe_ctor_create_errors.k:15:14: error [SC364E]: '@create' allocates and constructs one object: its operand is a construction, 'T(args)' or 'T { field: value }'
// CHECK-NEXT: unsafe_ctor_create_errors.k:15:22: note [SC364N]: this is the operand
// CHECK: unsafe_ctor_create_errors.k:16:14: error [SC364E]: '@create' allocates and constructs one object: its operand is a construction, 'T(args)' or 'T { field: value }'
// CHECK-NEXT: unsafe_ctor_create_errors.k:16:22: note [SC364N]: this is the operand
// CHECK: unsafe_ctor_create_errors.k:17:14: error [SC364E]: '@create' allocates and constructs one object: its operand is a construction, 'T(args)' or 'T { field: value }'
// CHECK-NEXT: unsafe_ctor_create_errors.k:17:22: note [SC364N]: this is the operand
// CHECK: unsafe_ctor_create_errors.k:18:14: error [SC364E]: '@alloc' allocates storage for a type and constructs nothing: its operand is the type, '@alloc T' or '@alloc(count: n) T'
// CHECK-NEXT: unsafe_ctor_create_errors.k:18:21: note [SC364N]: this is the operand; a type that is not a name is given one with 'type'
// CHECK: unsafe_ctor_create_errors.k:19:14: error [SC364E]: '@create' applies to the whole member access after it; a member of the object it creates is reached through parentheses: '(@create T(args))->member'
// CHECK-NEXT: fix-it:"{{.*}}unsafe_ctor_create_errors.k":{19:14-19:14}:"("
// CHECK-NEXT: fix-it:"{{.*}}unsafe_ctor_create_errors.k":{19:37-19:37}:")"
// CHECK-NEXT: fix-it:"{{.*}}unsafe_ctor_create_errors.k":{19:37-19:38}:"->"
// CHECK-NEXT: unsafe_ctor_create_errors.k:19:37: note [SC364N]: this member access is part of the operand
