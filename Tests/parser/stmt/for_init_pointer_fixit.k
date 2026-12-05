// SC226W on a C-style `for` init bound to a pointer inserts the stars of
// its depth, `unsafe **` here. The fixed header,
// `for var unsafe **it = pp; ...`, parses and type-checks
// (for_init_pointer_shorthand.k runs it).

fn main() -> i32 {
    var a:  [i32; 2]            = [1, 2]
    var p:  unsafe *i32         = unsafe &a[0]
    var pp: unsafe *unsafe *i32 = unsafe &p
    var *s                      = &a[1]
    var n                       = 0
    for var it = pp; n < 1; n += 1 { }
    for var kt = &s; n < 2; n += 1 { }
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: for_init_pointer_fixit.k:12:13: warning [SC226W]: 'it' is a pointer; write 'unsafe **it'
// CHECK-NEXT: fix-it:{{.*}}:{12:13-12:13}:"unsafe **"
// CHECK: for_init_pointer_fixit.k:13:13: warning [SC226W]: 'kt' is a pointer; write '**kt'
// CHECK-NEXT: fix-it:{{.*}}:{13:13-13:13}:"**"
