// `@always_inline` applies only to a function, as `@no_inline` does. On a
// type alias, a struct, a local variable, or a statement it is SC143E with a
// fix-it that removes it. On a local function it applies.

class T { var v: i32 }

@always_inline
type Alias = i32

@always_inline
struct S { var x: i32 }

fn f(p: *T) -> i32 {
    @always_inline var y: i32 = 1
    @always_inline
    p
    @always_inline if true { }
    @always_inline
    fn g() -> i32 { return 2 }
    return y + g()
}

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: always_inline_misplaced.k:7:1: error [SC143E]: '@always_inline' applies only to a function
// CHECK-NEXT: fix-it:"{{.*}}always_inline_misplaced.k":{7:1-7:15}:""
// CHECK: always_inline_misplaced.k:10:1: error [SC143E]: '@always_inline' applies only to a function
// CHECK-NEXT: fix-it:"{{.*}}always_inline_misplaced.k":{10:1-10:15}:""
// CHECK: always_inline_misplaced.k:14:5: error [SC143E]: '@always_inline' applies only to a function
// CHECK-NEXT: fix-it:"{{.*}}always_inline_misplaced.k":{14:5-14:19}:""
// CHECK: always_inline_misplaced.k:15:5: error [SC143E]: '@always_inline' applies only to a function
// CHECK-NEXT: fix-it:"{{.*}}always_inline_misplaced.k":{15:5-15:19}:""
// CHECK: always_inline_misplaced.k:17:5: error [SC143E]: '@always_inline' applies only to a function
// CHECK-NEXT: fix-it:"{{.*}}always_inline_misplaced.k":{17:5-17:19}:""
